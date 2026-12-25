// 跳过规则引擎。
//
// 移植自 BiliFlashDrop / BilibiliSponsorBlock 的 src/content/skipRules/
// （GPL-3.0），见 THIRD_PARTY_NOTICES.md。
//
// [evaluateRules] 是纯函数：给它片段、播放状态和上一轮的结果，算出这一轮该跳到
// 哪里、要不要快进或静音、显示哪些卡片。真正操作播放器的是
// lib/pages/sponsor_block/block_mixin.dart。

import 'dart:math' as math;

import 'package:PiliPlus/utils/skip_rules/types.dart';

export 'package:PiliPlus/utils/skip_rules/types.dart';

/// 顺序有意义：先更新经过和用户操作，再算跳转，最后才生成卡片。
RulePlan evaluateRules(RuleState previous, RuleInput input, RuleEvent event) {
  input = prepareSegmentPolicies(input);
  final plan = RulePlan(
    state: RuleState(
      time: input.time,
      visits: {
        for (final MapEntry(:key, :value) in previous.visits.entries)
          key: value.copy(),
      },
      reviews: {...previous.reviews},
    ),
  );
  final visits = plan.state.visits;

  _updateVisits(plan, input, event);
  _applyUserIntent(plan, input, event);
  _resolveOverlap(plan, input, event);
  _applyResumePreferences(plan, input, event);
  for (final segment in input.segments) {
    _planSegmentPlayback(plan, segment, input, event);
  }

  _planPoi(plan, input);

  if (plan.seek == null && input.canRun && !input.disabled) {
    final candidates = input.segments
        .where(
          (s) =>
              s.action == .skip &&
              s.end > input.time &&
              visits[s.id]!.automatic &&
              visits[s.id]!.phase != .completed &&
              playbackMethod(s, speedUp: input.speedUp) == .seek,
        )
        .toList();
    for (final start in candidates) {
      if (!start.contains(input.time)) continue;
      final members = mergeSeek(start, candidates);
      plan.seek = RuleSeek(
        time: members.map((s) => s.end).reduce(math.max),
        ids: members.map((s) => s.id).toList(),
        isUndo: false,
      );
      break;
    }
  }

  for (final segment in input.segments) {
    _projectCard(plan, segment);
  }
  return plan;
}

// ---------------------------------------------------------------------------
// 分类设置 → 有效策略
// ---------------------------------------------------------------------------

/// 所有命中的规则依次生效，后面的可以覆盖前面的。
RuleInput prepareSegmentPolicies(RuleInput input) {
  final settings = input.settings;
  final full = {
    ...input.fullVideoCategories,
    for (final s in input.segments)
      if (s.action == .full && s.category != null) s.category!,
  };
  final hasMusic =
      input.hasMusic ||
      input.segments.any((s) => s.category == 'music_offtopic');

  return input.withSegments(
    input.segments.map((s) {
      var policy = s.policy;
      if (settings.autoSkipOnMusicVideos &&
          hasMusic &&
          s.action == .skip &&
          policy != .ignore) {
        policy = .auto;
      }
      if (settings.manualSkipOnFullVideo &&
          full.contains(s.category) &&
          policy == .auto) {
        policy = .manual;
      }
      final duration = s.end - s.start;
      if ((duration > 0 && duration < settings.minDuration) ||
          (s.action == .mute && !settings.muteSegments) ||
          s.hidden) {
        policy = .ignore;
      }
      return policy == s.policy ? s : s.copyWith(policy: policy);
    }).toList(),
  );
}

// ---------------------------------------------------------------------------
// 进入和离开
// ---------------------------------------------------------------------------

void _updateVisits(RulePlan plan, RuleInput input, RuleEvent event) {
  final visits = plan.state.visits;
  final time = input.time;
  final isSeek = identical(event, RuleEvent.seek);
  final known = {for (final s in input.segments) s.id};

  for (final MapEntry(:key, value: visit) in visits.entries) {
    if (known.contains(key)) continue;
    // 数据里没有的片段不能再影响播放；还在原来的范围里时保留用户的操作，
    // 避免数据重新出现后又自动处理
    visit.phase = null;
    if (!visit.contains(time)) {
      visit
        ..inside = false
        ..entered = false
        ..excluded = null
        ..overlapOverride = false;
    }
  }

  final applied = event is AppliedEvent ? event.ids.toSet() : const <String>{};
  for (final segment in input.segments) {
    final inside = segment.contains(time);
    var visit = visits[segment.id] ??= Visit(
      start: segment.start,
      end: segment.end,
    );
    if (inside && !visit.inside && !applied.contains(segment.id)) {
      visit = visits[segment.id] = Visit(
        number: visit.number + 1,
        inside: true,
        entered: true,
        auto: (!isSeek || input.skipOnEntry) && !segment.onceDone,
        // 在预告里就取消了
        excluded: visit.entered ? null : visit.excluded,
        start: segment.start,
        end: segment.end,
      );
    }
    if (!inside && visit.inside) {
      final naturalEnd = !isSeek && time >= segment.end;
      visit
        ..phase = switch (visit.phase) {
          .speeding || .muted when naturalEnd => .completed,
          .completed => .completed,
          _ => null,
        }
        ..excluded = null
        ..manual = null
        ..overlapOverride = false
        ..entered = false
        ..auto = true;
    }
    if (!inside && !visit.entered && time >= segment.end) {
      visit.excluded = null;
    }
    visit
      ..inside = inside
      ..start = segment.start
      ..end = segment.end;
    if (applied.contains(segment.id)) {
      if (visit.number == 0) visit.number = 1;
      visit
        ..phase = .completed
        ..auto = false;
    }
  }
}

// ---------------------------------------------------------------------------
// 用户操作
// ---------------------------------------------------------------------------

void _applyUserIntent(RulePlan plan, RuleInput input, RuleEvent event) {
  final visits = plan.state.visits;
  switch (event) {
    case UserRateEvent(:final ids):
      for (final id in ids) {
        final visit = visits[id];
        if (visit == null || !visit.inside) continue;
        visit
          ..excluded = .userRate
          ..phase = .speedPaused;
      }
    case CommandEvent(:final kind, :final id, :final forceSeek):
      final segment = _find(input, id);
      if (segment == null) return;
      final visit = visits[id]!;
      switch (kind) {
        case .dismiss:
          visit
            ..excluded = .dismiss
            ..phase = null;
        case .deny:
          _deny(visit, .cancel);
        case .undo:
          _deny(visit, .undo);
          if (segment.action != .mute || forceSeek) {
            plan.seek = RuleSeek(time: segment.start, ids: [id], isUndo: true);
          }
        case .pauseSpeed:
          visit
            ..excluded = .pauseSpeed
            ..phase = .speedPaused;
        case .allow:
          _allow(visit);
        case .resumeSpeed:
          _allow(visit);
          visit.manual = .speed;
        case .skip:
          if (segment.action == .mute && !forceSeek) {
            visit
              ..excluded = null
              ..auto = true
              ..manual = .mute
              ..phase = .muted;
          } else {
            plan.seek = RuleSeek(time: segment.end, ids: [id], isUndo: false);
          }
      }
    case SimpleEvent() || AppliedEvent():
  }
}

void _deny(Visit visit, VisitExclusion reason) => visit
  ..excluded = reason
  ..manual = null
  ..phase = .pending;

void _allow(Visit visit) => visit
  ..excluded = null
  ..auto = true
  ..phase = null;

RuleSegment? _find(RuleInput input, String id) {
  for (final s in input.segments) {
    if (s.id == id) return s;
  }
  return null;
}

/// 卡片上的主按钮做什么
CommandEvent primaryAction(
  String id, {
  required CardPhase phase,
  required bool automatic,
  bool forceSeek = false,
}) => CommandEvent(
  switch (phase) {
    .preview => automatic && !forceSeek ? .deny : .allow,
    .completed || .muted when !forceSeek => .undo,
    _ => .skip,
  },
  id,
  forceSeek: forceSeek,
);

// ---------------------------------------------------------------------------
// 重叠：撤销一个片段后，回看期间和它重叠的片段先不自动处理
// ---------------------------------------------------------------------------

void _resolveOverlap(RulePlan plan, RuleInput input, RuleEvent event) {
  final reviews = plan.state.reviews;
  final visits = plan.state.visits;
  final segments = {for (final s in input.segments) s.id: s};
  reviews.removeWhere(
    (id, _) => !(segments[id]?.contains(input.time) ?? false),
  );

  if (event case CommandEvent(:final kind, :final id, :final forceSeek)) {
    if (segments[id] case final source?) {
      switch (kind) {
        case .undo:
          final action = source.action == .mute && !forceSeek
              ? SegmentAction.mute
              : SegmentAction.skip;
          reviews[id] = action;
          visits[id]!.overlapOverride = false;
          // 新的撤销比之前「继续处理」的操作更新，以它为准
          for (final target in input.segments) {
            if (target.action == action && source.overlaps(target)) {
              visits[target.id]!.overlapOverride = false;
            }
          }
        case .skip || .allow || .resumeSpeed:
          reviews.remove(id);
          visits[id]!.overlapOverride = true;
        case .dismiss || .deny || .pauseSpeed:
      }
    }
  }

  for (final target in input.segments) {
    if (target.policy != .auto || visits[target.id]!.overlapOverride) continue;
    final sources = [
      for (final MapEntry(key: id, value: action) in reviews.entries)
        if (id != target.id &&
            action == target.action &&
            segments[id]!.overlaps(target))
          id,
    ];
    if (sources.isNotEmpty) plan.protectedBy[target.id] = sources..sort();
  }
}

// ---------------------------------------------------------------------------
// 暂停后恢复
// ---------------------------------------------------------------------------

void _applyResumePreferences(RulePlan plan, RuleInput input, RuleEvent event) {
  for (final segment in input.segments) {
    final visit = plan.state.visits[segment.id]!;
    if (!visit.inside || segment.action != .skip || visit.phase == .completed) {
      visit.resumeFrom = null;
      continue;
    }
    // 暂停时用户在卡片上的操作优先于恢复偏好
    if (event
        case CommandEvent(
          :final id,
          kind: .skip || .allow || .resumeSpeed,
        )
        when id == segment.id) {
      visit.resumeFrom = input.canRun ? null : .explicit;
      continue;
    }
    if (!eligibility(plan, segment, visit, input).automatic) {
      visit.resumeFrom = null;
      continue;
    }
    if (input.paused) {
      visit.resumeFrom ??= visit.phase == .speeding ? .speed : .pending;
      continue;
    }
    // 只是缓冲，不算用户暂停
    if (input.waiting || visit.resumeFrom == null) continue;
    final from = visit.resumeFrom!;
    visit.resumeFrom = null;
    if (from == .explicit) continue;
    final action = from == .speed
        ? input.speedUpResumeAction
        : input.resumeAction;
    if (action != .manual) continue;
    visit.auto = false;
    if (from == .speed) {
      visit
        ..excluded = .pauseSpeed
        ..phase = .speedPaused;
    } else {
      visit.phase = .pending;
    }
  }
}

// ---------------------------------------------------------------------------
// 能不能处理、怎么处理
// ---------------------------------------------------------------------------

typedef Eligibility = ({bool available, bool automatic});

/// 第一条命中的限制生效。
Eligibility eligibility(
  RulePlan plan,
  RuleSegment segment,
  Visit visit,
  RuleInput input,
) {
  const Eligibility excluded = (available: false, automatic: false);
  const Eligibility manual = (available: true, automatic: false);

  if (!segment.start.isFinite ||
      !segment.end.isFinite ||
      segment.start < 0 ||
      segment.end <= segment.start ||
      segment.action == .full ||
      segment.action == .poi) {
    return excluded;
  }
  if (visit.excluded == .dismiss || input.disabled) return excluded;
  if (segment.policy == .ignore || segment.policy == .mark) return excluded;
  if (visit.excluded != null || !visit.auto) return manual;
  if (segment.policy == .manual && visit.manual == null) return manual;
  if (plan.protectedBy[segment.id]?.isNotEmpty ?? false) return manual;
  return (available: true, automatic: true);
}

enum PlaybackMethod { seek, speed, mute }

PlaybackMethod playbackMethod(RuleSegment segment, {required bool speedUp}) {
  if (segment.action == .mute) return .mute;
  return speedUp && segment.end - segment.start >= 0.5 ? .speed : .seek;
}

void _planSegmentPlayback(
  RulePlan plan,
  RuleSegment segment,
  RuleInput input,
  RuleEvent event,
) {
  final id = segment.id;
  final visit = plan.state.visits[id]!;
  final (:available, :automatic) = eligibility(plan, segment, visit, input);
  visit.automatic = automatic;
  if (!available) {
    visit.phase = null;
    return;
  }

  final canRun = input.canRun;
  if (visit.inside && visit.phase != .completed) {
    final method = playbackMethod(segment, speedUp: input.speedUp);
    if (automatic && canRun) {
      visit.phase = switch (method) {
        .mute => .muted,
        .speed => .speeding,
        .seek => .pending,
      };
    } else if (!canRun &&
        automatic &&
        ((visit.phase == .speeding && method == .speed) ||
            (visit.phase == .muted && method == .mute))) {
      // 暂停、缓冲时保留已经生效的效果
    } else if (visit.excluded == .pauseSpeed || visit.excluded == .userRate) {
      visit.phase = .speedPaused;
    } else if (visit.phase != .muted ||
        !(event is CommandEvent && event.kind == .skip)) {
      visit.phase = .pending;
    }
    plan
      ..retainSpeed |= visit.phase == .speeding
      ..retainMute |= visit.phase == .muted;
    if (canRun && visit.phase == .speeding) plan.speed.add(id);
    if (canRun && visit.phase == .muted) plan.mute.add(id);
  } else if (!visit.inside && input.time < segment.start) {
    visit.phase =
        input.previewLead > 0 &&
            segment.start - input.time <= input.previewLead &&
            segment.policy == .auto &&
            !segment.onceDone
        ? .preview
        : null;
  }
}

/// 精彩时刻是一个点，不参与区间合并。
void _planPoi(RulePlan plan, RuleInput input) {
  if (input.disabled) return;
  final highlights =
      input.segments
          .where(
            (s) =>
                s.action == .poi &&
                s.end.isFinite &&
                s.end > input.time &&
                plan.state.visits[s.id]!.excluded == null,
          )
          .toList()
        ..sort((a, b) => b.start.compareTo(a.start));
  for (final s in highlights) {
    if (s.policy == .manual || (s.policy == .auto && s.onceDone)) {
      plan.poi = s.id;
      break;
    }
  }
  if (plan.seek != null || !input.canRun) return;
  for (final s in highlights) {
    if (s.policy == .auto && !s.onceDone) {
      plan.seek = RuleSeek(time: s.end, ids: [s.id], isUndo: false);
      break;
    }
  }
}

/// 只合并相邻或重叠的片段，不跨过中间的正片。
List<RuleSegment> mergeSeek(RuleSegment start, List<RuleSegment> candidates) {
  final members = {start.id: start};
  var end = start.end;
  for (var changed = true; changed;) {
    changed = false;
    for (final s in candidates) {
      if (!members.containsKey(s.id) && s.start <= end && s.end > start.start) {
        members[s.id] = s;
        if (s.end > end) {
          end = s.end;
          changed = true;
        }
      }
    }
  }
  return members.values.toList()..sort((a, b) {
    final res = a.start.compareTo(b.start);
    return res != 0 ? res : a.id.compareTo(b.id);
  });
}

/// 从 [from] 秒开始播时，开头要跳过哪些片段、从哪里开始。离开头不到 0.1 秒的
/// 片段也算
({double time, List<String> ids}) leadingSkip(
  List<RuleSegment> segments, {
  required double from,
  PolicySettings policy = const PolicySettings(),
}) {
  final input = prepareSegmentPolicies(
    RuleInput(time: from, segments: segments, settings: policy),
  );
  final sorted =
      input.segments
          .where(
            (s) =>
                s.action == .skip &&
                s.policy == .auto &&
                !s.onceDone &&
                s.end > s.start,
          )
          .toList()
        ..sort((a, b) => a.start.compareTo(b.start));
  var time = from;
  final ids = <String>[];
  for (final s in sorted) {
    if (s.start - time >= 0.1) break;
    if (s.end <= time) continue;
    ids.add(s.id);
    time = s.end;
  }
  return (time: time, ids: ids);
}

void _projectCard(RulePlan plan, RuleSegment segment) {
  final visit = plan.state.visits[segment.id]!;
  final phase = visit.phase;
  if (phase == null) return;
  plan.cards[segment.id] = RuleCard(
    visit: visit.number,
    phase: phase,
    automatic: visit.automatic,
    deadline: switch (phase) {
      .completed => null,
      .preview => segment.start,
      _ => segment.end,
    },
  );
}

// ---------------------------------------------------------------------------
// 倍速和静音
// ---------------------------------------------------------------------------

class PlaybackState {
  const PlaybackState({
    required this.rate,
    required this.muted,
    this.speed,
    this.mute,
  });

  final double rate;
  final bool muted;

  /// 由快进接管时，原来的倍速和目标倍速
  final ({double original, double target})? speed;

  /// 由静音片段接管时，原来是不是静音
  final ({bool original})? mute;

  @override
  bool operator ==(Object other) =>
      other is PlaybackState &&
      other.rate == rate &&
      other.muted == muted &&
      other.speed == speed &&
      other.mute == mute;

  @override
  int get hashCode => Object.hash(rate, muted, speed, mute);

  @override
  String toString() => 'PlaybackState($rate, $muted, $speed, $mute)';
}

/// [maxRate]：播放器支持的最高倍速，iOS 系统播放器只有 2 或 3 倍
double speedUpTarget(
  double original,
  double configuredRate, [
  double maxRate = 16,
]) {
  final configured = configuredRate.clamp(1.1, 16.0);
  return math.min(
    math.max(maxRate, original),
    (configured - original).abs() <= 0.05
        ? original + configured
        : math.max(configured, original),
  );
}

/// 算出下一步的倍速和静音。只恢复仍由我们控制的值：用户中途改过就不动。
PlaybackState transitionPlayback(
  PlaybackState current, {
  required bool speed,
  required bool mute,
  required bool retainSpeed,
  required bool retainMute,
  required bool canRun,
  required double configuredRate,
  double maxRate = 16,
}) {
  var rate = current.rate;
  var muted = current.muted;
  var ownedSpeed = current.speed;
  var ownedMute = current.mute;

  if (canRun && speed) {
    final original = ownedSpeed?.original ?? rate;
    ownedSpeed = (
      original: original,
      target: speedUpTarget(original, configuredRate, maxRate),
    );
    rate = ownedSpeed.target;
  } else if (canRun || !retainSpeed) {
    if (ownedSpeed != null && rate == ownedSpeed.target) {
      rate = ownedSpeed.original;
    }
    ownedSpeed = null;
  }

  if (canRun && mute) {
    ownedMute ??= (original: muted);
    muted = true;
  } else if (canRun || !retainMute) {
    if (ownedMute != null && muted) muted = ownedMute.original;
    ownedMute = null;
  }

  return PlaybackState(
    rate: rate,
    muted: muted,
    speed: ownedSpeed,
    mute: ownedMute,
  );
}
