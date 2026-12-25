// 移植自 BiliFlashDrop / BilibiliSponsorBlock 的 test/skipRules.test.ts、
// segmentPolicies.test.ts、skipRuleOverlap.test.ts、skipRuleResume.test.ts 和
// rulePlayback.test.ts（GPL-3.0），见 THIRD_PARTY_NOTICES.md。
// 去掉了只和插件「编辑草稿」有关的用例，补上了「跳过一次」。

import 'package:PiliPlus/utils/skip_rules/engine.dart';
import 'package:flutter_test/flutter_test.dart';

RuleSegment seg([
  String id = 'A',
  double start = 10,
  double end = 20,
  SkipPolicy policy = .auto,
  SegmentAction action = .skip,
  String? category,
]) => RuleSegment(
  id: id,
  start: start,
  end: end,
  policy: policy,
  action: action,
  category: category,
);

class Session {
  Session([RuleInput? input])
    : input = input ?? RuleInput(time: 0, segments: [seg()]);

  RuleInput input;
  RuleState state = RuleState();

  RulePlan call(
    double time, [
    RuleEvent event = RuleEvent.time,
    RuleInput Function(RuleInput)? change,
  ]) {
    // 只影响这一次
    var next = input.copyWith(time: time);
    if (change != null) next = change(next);
    final plan = evaluateRules(state, next, event);
    state = plan.state;
    return plan;
  }

  RulePlan cmd(
    double time,
    CommandKind kind, [
    String id = 'A',
    bool forceSeek = false,
    RuleInput Function(RuleInput)? change,
  ]) => call(time, CommandEvent(kind, id, forceSeek: forceSeek), change);
}

Session session({
  List<RuleSegment>? segments,
  bool speedUp = false,
  bool paused = false,
  bool skipOnEntry = true,
  double previewLead = 0,
  ResumeAction resumeAction = .resume,
  ResumeAction speedUpResumeAction = .resume,
}) => Session(
  RuleInput(
    time: 0,
    segments: segments ?? [seg()],
    speedUp: speedUp,
    paused: paused,
    skipOnEntry: skipOnEntry,
    previewLead: previewLead,
    resumeAction: resumeAction,
    speedUpResumeAction: speedUpResumeAction,
  ),
);

RuleInput pausedInput(RuleInput i) => i.copyWith(paused: true);
RuleInput playingInput(RuleInput i) => i.copyWith(paused: false);

void main() {
  group('进入、离开和用户操作', () {
    for (final from in [5.0, 25.0]) {
      test('从 $from 秒进入片段，不看方向都自动跳过', () {
        final step = session()..call(from);
        expect(step(15, RuleEvent.seek).seek?.time, 20);
      });
    }

    test('在片段里拖动保持手动，改了设置也一样', () {
      final step = session()..call(5);
      expect(
        step(12, RuleEvent.seek, (i) => i.copyWith(skipOnEntry: false)).seek,
        isNull,
      );
      expect(step(18, RuleEvent.seek).seek, isNull);
    });

    test('一次拖动对 A 是片段内移动，对 B 是新进入', () {
      final step = session(
        segments: [seg('A', 10, 30, .manual), seg('B', 20, 40)],
      )..call(15);
      expect(step(25, RuleEvent.seek).seek?.ids, ['B']);
    });

    test('暂停时不自动处理，恢复后按最后的位置处理', () {
      final step = session()..call(5);
      expect(step(12, RuleEvent.seek, pausedInput).seek, isNull);
      step(18, RuleEvent.seek, pausedInput);
      expect(step(18, RuleEvent.resume).seek?.time, 20);
    });

    test('暂停时拖进又拖出，恢复后不跳', () {
      final step = session()
        ..call(5)
        ..call(12, RuleEvent.seek, pausedInput)
        ..call(22, RuleEvent.seek, pausedInput);
      expect(step(22, RuleEvent.resume).seek, isNull);
    });

    test('关闭只管这一次经过，刷新数据和片段内拖动都保留', () {
      final step = session(speedUp: true)..call(12);
      expect(step.cmd(12, .dismiss).speed, isEmpty);
      expect(step(15, RuleEvent.data).cards, isEmpty);
      expect(step(18, RuleEvent.seek).speed, isEmpty);
      step(25, RuleEvent.seek);
      expect(step(15, RuleEvent.seek).speed, ['A']);
    });

    test('在预告里关闭只跳过即将到来的那次', () {
      final step = session(previewLead: 3);
      expect(step(8).cards['A']!.phase, CardPhase.preview);
      step.cmd(8, .dismiss);
      expect(step(10).seek, isNull);
      step(21);
      expect(step(12, RuleEvent.seek).seek?.time, 20);
    });

    test('点了跳过立即执行，快进和暂停时也一样', () {
      final step = session(speedUp: true, paused: true)..call(12);
      expect(step.cmd(12, .skip).seek?.time, 20);
    });

    test('撤销回到片段开头，不会马上又被跳过', () {
      final step = session()
        ..call(15)
        ..call(20, const AppliedEvent(['A']));
      final undo = step.cmd(20, .undo);
      expect(undo.seek?.time, 10);
      expect(undo.seek?.isUndo, isTrue);
      expect(step(10, RuleEvent.handoff).seek, isNull);
    });

    test('在预告里取消时原地更新卡片，到了也不跳', () {
      final step = session(previewLead: 3);
      final first = step(8).cards['A']!;
      expect(first.automatic, isTrue);
      final cancelled = step.cmd(8, .deny).cards['A']!;
      expect(cancelled.automatic, isFalse);
      expect(cancelled.visit, first.visit);
      expect(step(10).seek, isNull);
    });

    test('相邻片段快进不断档，卡片各自独立', () {
      final step = session(speedUp: true, segments: [seg(), seg('B', 20, 30)]);
      expect(step(12).speed, ['A']);
      final next = step(20);
      expect(next.speed, ['B']);
      expect(next.cards['A']!.phase, CardPhase.completed);
      expect(next.cards['B']!.phase, CardPhase.speeding);
    });

    test('重叠时关闭一个，另一个继续', () {
      final step = session(
        speedUp: true,
        segments: [seg('A', 10, 30), seg('B', 15, 20)],
      )..call(16);
      final result = step.cmd(16, .dismiss);
      expect(result.speed, ['B']);
      expect(result.cards['A'], isNull);
      expect(step(20).speed, isEmpty);
    });

    test('片段变短后立即停止快进', () {
      final step = session(speedUp: true, segments: [seg('A', 10, 60)]);
      expect(step(25).speed, ['A']);
      final refreshed = step(
        25,
        RuleEvent.data,
        (i) => i.copyWith(segments: [seg()]),
      );
      expect(refreshed.speed, isEmpty);
      expect(refreshed.cards['A']!.phase, CardPhase.completed);
    });

    test('用户改倍速后，重叠的快进一起放手', () {
      final step = session(
        speedUp: true,
        segments: [seg('A', 10, 30), seg('B', 15, 40)],
      );
      expect(step(16).speed, ['A', 'B']);
      final changed = step(16, const UserRateEvent(['A', 'B']));
      expect(changed.speed, isEmpty);
      expect(changed.state.visits['A']!.excluded, VisitExclusion.userRate);
      expect(changed.state.visits['B']!.excluded, VisitExclusion.userRate);
      expect(step(19, RuleEvent.seek).speed, isEmpty);
      expect(step(19, RuleEvent.resume).speed, isEmpty);
      step(45, RuleEvent.seek);
      expect(step(16, RuleEvent.seek).speed, ['A', 'B']);
    });

    test('暂停和「拖进时不处理」互不影响', () {
      final step = session(speedUp: true, skipOnEntry: false)..call(0);
      expect(step(12, RuleEvent.seek, pausedInput).speed, isEmpty);
      expect(step(12, RuleEvent.resume).speed, isEmpty);
      expect(step.cmd(12, .resumeSpeed).speed, ['A']);
    });

    test('卡片的期限只看阶段，不看处理方式', () {
      for (final speedUp in [false, true]) {
        final step = session(speedUp: speedUp, previewLead: 3);
        expect(step(8).cards['A']!.deadline, 10);
        expect(step(12, RuleEvent.pause, pausedInput).cards['A']!.deadline, 20);
        expect(
          step(20, const AppliedEvent(['A'])).cards['A']!.deadline,
          isNull,
        );
      }
    });

    test('停用时什么都不做', () {
      final step = session(
        previewLead: 3,
        segments: [seg(), seg('P', 25, 25, .auto, .poi)],
      );
      RuleInput off(RuleInput i) => i.copyWith(disabled: true);
      for (final time in [8.0, 12.0]) {
        final plan = step(time, RuleEvent.time, off);
        expect(plan.seek, isNull);
        expect(plan.cards, isEmpty);
        expect(plan.poi, isNull);
      }
    });

    test('不修改传入的状态', () {
      final state = RuleState(time: 0);
      final input = RuleInput(time: 12, segments: [seg()]);
      expect(evaluateRules(state, input, RuleEvent.time).seek?.time, 20);
      expect(state.visits, isEmpty);
      expect(state.reviews, isEmpty);
    });
  });

  group('合并跳过', () {
    test('不跨过中间的正片', () {
      final step = session(segments: [seg(), seg('B', 20.1, 30)]);
      expect(step(12).seek?.time, 20);
    });

    for (final first in SkipPolicy.values) {
      for (final second in SkipPolicy.values) {
        test('相邻 ${first.name} → ${second.name}', () {
          final plan = session(
            segments: [seg('A', 10, 20, first), seg('B', 20, 30, second)],
          )(12);
          expect(
            plan.seek?.time,
            first != .auto
                ? null
                : second == .auto
                ? 30
                : 20,
          );
          expect(
            plan.cards.containsKey('A'),
            first == .auto || first == .manual,
          );
        });
      }
    }

    test('撤销合并跳过时回到选中的片段，其他成员不会再跳', () {
      final step = session(segments: [seg('A', 10, 30), seg('B', 20, 40)])
        ..call(15)
        ..call(40, const AppliedEvent(['A', 'B']));
      expect(step.cmd(40, .undo, 'B').seek?.time, 20);
      expect(step(20, RuleEvent.handoff).seek, isNull);
      expect(step(25).seek, isNull);
    });
  });

  group('静音', () {
    test('手动静音一直有效，撤销时不移动进度', () {
      final step = session(segments: [seg('M', 10, 30, .manual, .mute)])
        ..call(12);
      expect(step.cmd(12, .skip, 'M').mute, ['M']);
      expect(step(14).mute, ['M']);
      final cancelled = step.cmd(14, .undo, 'M');
      expect(cancelled.mute, isEmpty);
      expect(cancelled.seek, isNull);
      expect(step(16).mute, isEmpty);
    });

    test('只有明确要求时静音片段才移动进度', () {
      final step = session(segments: [seg('M', 10, 30, .manual, .mute)]);
      expect(step.cmd(12, .skip, 'M', true).seek?.time, 30);
    });

    test('快进里的手动静音片段不会自己静音', () {
      final plan = session(
        speedUp: true,
        segments: [seg('A', 10, 30), seg('M', 12, 18, .manual, .mute)],
      )(15);
      expect(plan.speed, ['A']);
      expect(plan.mute, isEmpty);
      expect(plan.cards['M']!.phase, CardPhase.pending);
    });

    test('缓冲时不提前静音', () {
      final step = session(
        speedUp: true,
        segments: [seg('A', 10, 60), seg('M', 20, 30, .auto, .mute)],
      )..call(15);
      for (var i = 0; i < 10; i++) {
        final plan = step(
          15,
          RuleEvent.time,
          (i) => i.copyWith(waiting: true),
        );
        expect(plan.mute, isEmpty);
      }
      expect(step(21, RuleEvent.resume).mute, ['M']);
    });

    test('关掉静音片段不影响普通跳过，也不会变成跳过', () {
      const off = PolicySettings(muteSegments: false);
      RuleInput input(SegmentAction action, PolicySettings settings) =>
          RuleInput(
            time: 15,
            settings: settings,
            segments: [seg('A', 10, 20, .auto, action)],
          );
      RulePlan run(SegmentAction action, PolicySettings settings) =>
          evaluateRules(RuleState(), input(action, settings), RuleEvent.data);
      expect(run(.skip, off).seek?.time, 20);
      expect(run(.mute, off).mute, isEmpty);
      expect(run(.mute, off).seek, isNull);
      final on = run(.mute, const PolicySettings());
      expect(on.mute, ['A']);
      expect(on.seek, isNull);
    });
  });

  group('精彩时刻', () {
    RuleSegment point(SkipPolicy policy) => seg('P', 25, 25, policy, .poi);

    test('手动时给出入口，自动时直接跳过去', () {
      expect(session(segments: [point(.manual)])(0).poi, 'P');
      final auto = session(segments: [point(.auto)])(0);
      expect(auto.seek?.time, 25);
      expect(auto.poi, isNull);
    });

    test('过了就不再显示', () {
      expect(session(segments: [point(.manual)])(26).poi, isNull);
    });
  });

  group('跳过一次', () {
    RuleInput done(RuleInput i) => i.copyWith(
      segments: const [
        RuleSegment(
          id: 'A',
          start: 10,
          end: 20,
          policy: .auto,
          onceDone: true,
        ),
      ],
    );

    test('处理过以后再进来只给手动入口，也不预告', () {
      final step = session(previewLead: 3)
        ..call(12)
        ..call(20, const AppliedEvent(['A']))
        ..call(5, RuleEvent.seek, done);
      expect(step(8, RuleEvent.time, done).cards, isEmpty);
      final again = step(12, RuleEvent.time, done);
      expect(again.seek, isNull);
      expect(again.cards['A']!.phase, CardPhase.pending);
      expect(again.cards['A']!.automatic, isFalse);
      expect(step.cmd(12, .skip, 'A', false, done).seek?.time, 20);
    });

    test('自动去过的精彩时刻改为手动入口', () {
      final plan = session(
        segments: const [
          RuleSegment(
            id: 'P',
            start: 25,
            end: 25,
            policy: .auto,
            action: .poi,
            onceDone: true,
          ),
        ],
      )(0);
      expect(plan.seek, isNull);
      expect(plan.poi, 'P');
    });
  });

  group('分类设置和视频信息', () {
    RuleInput input(
      SkipPolicy policy,
      PolicySettings settings, {
      List<RuleSegment> more = const [],
      double time = 15,
      bool paused = false,
    }) => RuleInput(
      time: time,
      previewLead: 3,
      paused: paused,
      settings: settings,
      hasMusic: true,
      fullVideoCategories: const {'sponsor'},
      segments: [seg('A', 10, 20, policy, .skip, 'sponsor'), ...more],
    );

    for (final policy in SkipPolicy.values) {
      test('音乐视频和整片标签的规则按顺序作用于 ${policy.name}', () {
        for (final music in [false, true]) {
          for (final full in [false, true]) {
            final raw = input(
              policy,
              PolicySettings(
                autoSkipOnMusicVideos: music,
                manualSkipOnFullVideo: full,
              ),
            );
            final SkipPolicy expected = policy == .ignore
                ? .ignore
                : full && (music || policy == .auto)
                ? .manual
                : music
                ? .auto
                : policy;
            expect(prepareSegmentPolicies(raw).segments[0].policy, expected);
            expect(raw.segments[0].policy, policy);
            final plan = evaluateRules(RuleState(), raw, RuleEvent.data);
            expect(plan.seek != null, expected == .auto);
          }
        }
      });
    }

    test('整片标签只影响同一分类，并且先于合并', () {
      const settings = PolicySettings(manualSkipOnFullVideo: true);
      final more = [seg('B', 20, 30, .auto, .skip, 'selfpromo')];
      RulePlan run(double time) => evaluateRules(
        RuleState(),
        input(.auto, settings, more: more, time: time),
        RuleEvent.data,
      );
      expect(run(15).seek, isNull);
      expect(run(21).seek?.ids, ['B']);
    });

    test('短于设置时长的片段忽略，改设置后重新计算', () {
      final short = evaluateRules(
        RuleState(),
        input(.auto, const PolicySettings(minDuration: 11)),
        RuleEvent.data,
      );
      expect(short.seek, isNull);
      expect(short.cards, isEmpty);
      final plan = evaluateRules(
        short.state,
        input(.auto, const PolicySettings(minDuration: 10)),
        RuleEvent.data,
      );
      expect(plan.seek?.time, 20);
    });

    test('改设置不会推翻这次经过里的关闭', () {
      const base = PolicySettings();
      var plan = evaluateRules(
        RuleState(),
        input(.manual, base),
        RuleEvent.data,
      );
      plan = evaluateRules(
        plan.state,
        input(.manual, base),
        const CommandEvent(.dismiss, 'A'),
      );
      plan = evaluateRules(
        plan.state,
        input(
          .manual,
          const PolicySettings(autoSkipOnMusicVideos: true, minDuration: 11),
        ),
        RuleEvent.data,
      );
      plan = evaluateRules(
        plan.state,
        input(.manual, const PolicySettings(autoSkipOnMusicVideos: true)),
        RuleEvent.data,
      );
      expect(plan.seek, isNull);
      expect(plan.cards, isEmpty);
      expect(plan.state.visits['A']!.excluded, VisitExclusion.dismiss);
    });

    test('整片标签改为手动后，暂停时仍可以点跳过', () {
      final raw = input(
        .auto,
        const PolicySettings(manualSkipOnFullVideo: true),
        paused: true,
      );
      final plan = evaluateRules(RuleState(), raw, RuleEvent.data);
      expect(plan.seek, isNull);
      expect(plan.cards['A']!.automatic, isFalse);
      expect(
        evaluateRules(
          plan.state,
          raw,
          const CommandEvent(.skip, 'A'),
        ).seek?.time,
        20,
      );
    });

    test('点过反对票的片段不再处理', () {
      const hidden = RuleSegment(
        id: 'A',
        start: 10,
        end: 20,
        policy: .auto,
        hidden: true,
      );
      final plan = session(segments: const [hidden])(12);
      expect(plan.seek, isNull);
      expect(plan.cards, isEmpty);
    });
  });

  group('撤销后的重叠保护', () {
    final a = seg('A', 10, 20);
    final b = seg('B', 15, 30);

    Session overlap({
      List<RuleSegment>? segments,
      bool speedUp = true,
      bool paused = false,
    }) => session(
      segments: segments ?? [a, b],
      speedUp: speedUp,
      paused: paused,
    );

    Session review({
      List<RuleSegment>? segments,
      bool speedUp = true,
      bool paused = false,
    }) {
      final step = overlap(
        segments: segments,
        speedUp: speedUp,
        paused: paused,
      );
      step
        ..call(12)
        ..call(16)
        ..call(22);
      final undo = step.cmd(22, .undo);
      expect(undo.seek?.time, 10);
      expect(undo.seek?.ids, ['A']);
      expect(undo.seek?.isUndo, isTrue);
      step(10, RuleEvent.handoff);
      return step;
    }

    for (final paused in [false, true]) {
      test('回到 B 外面再进来仍受保护，暂停=$paused', () {
        final step = review(paused: paused);
        final inside = step(16, RuleEvent.seek);
        expect(inside.speed, isEmpty);
        expect(inside.protectedBy, {
          'B': ['A'],
        });
        expect(inside.state.visits['B']!.excluded, isNull);
        expect(inside.cards['B']!.phase, CardPhase.pending);
        expect(inside.cards['B']!.automatic, isFalse);
        expect(step(16, RuleEvent.resume, playingInput).speed, isEmpty);
        final end = step(20, RuleEvent.time, playingInput);
        expect(end.speed, ['B']);
        expect(end.protectedBy, isEmpty);
        expect(end.state.reviews, isEmpty);
      });
    }

    test('暂停时撤销，也会放开重叠片段正在生效的快进', () {
      final step = overlap()
        ..call(12)
        ..call(16)
        ..call(22);
      expect(
        step(22, RuleEvent.pause, pausedInput).cards['B']!.phase,
        CardPhase.speeding,
      );
      final undo = step.cmd(22, .undo, 'A', false, pausedInput);
      expect(undo.cards['B']!.phase, CardPhase.pending);
      expect(undo.speed, isEmpty);
      expect(undo.retainSpeed, isFalse);
    });

    test('直接跳过时，回看结束的位置才开始跳 B', () {
      final step = review(speedUp: false);
      expect(step(16).seek, isNull);
      final end = step(20).seek!;
      expect(end.time, 30);
      expect(end.ids, ['B']);
    });

    for (final (kind, reason) in [
      (CommandKind.dismiss, VisitExclusion.dismiss),
      (CommandKind.deny, VisitExclusion.cancel),
      (CommandKind.pauseSpeed, VisitExclusion.pauseSpeed),
    ]) {
      test('B 自己的 ${kind.name} 在 A 回看结束后仍有效', () {
        final step = review()..cmd(16, kind, 'B');
        final end = step(20);
        expect(end.speed, isEmpty);
        expect(end.state.visits['B']!.excluded, reason);
      });
    }

    test('关掉 A 的卡片不打断回看，离开 A 后放开 B', () {
      final step = review()..cmd(16, .dismiss);
      expect(step(18).speed, isEmpty);
      expect(step(22, RuleEvent.seek).speed, ['B']);
      expect(step(16, RuleEvent.seek).speed, unorderedEquals(['A', 'B']));
    });

    test('受保护时也可以手动跳过 B', () {
      final seek = review().cmd(16, .skip, 'B', false, pausedInput).seek!;
      expect(seek.time, 30);
      expect(seek.ids, ['B']);
      expect(seek.isUndo, isFalse);
    });

    for (final kind in [CommandKind.allow, CommandKind.resumeSpeed]) {
      test('${kind.name} 只解除 B 这一次的保护', () {
        final step = review();
        expect(step.cmd(16, kind, 'B').speed, ['B']);
        expect(step(17).speed, ['B']);
        step(12, RuleEvent.seek);
        expect(step(16, RuleEvent.seek).speed, isEmpty);
      });
    }

    test('更晚的撤销不会被之前的「继续」绕过', () {
      final step = review();
      expect(step.cmd(16, .resumeSpeed, 'B').speed, ['B']);
      expect(step.cmd(18, .undo).speed, isEmpty);
      step(10, RuleEvent.handoff);
      expect(step(16).speed, isEmpty);
      expect(step(20).speed, ['B']);
    });

    for (final policy in SkipPolicy.values) {
      test('B 为 ${policy.name} 时保持自己的行为', () {
        final step = review(
          segments: [
            a,
            b.copyWith(policy: policy),
          ],
        );
        final plan = step(16);
        expect(plan.protectedBy['B'], policy == .auto ? ['A'] : null);
        expect(plan.state.visits['B']!.excluded, isNull);
        expect(plan.speed, isEmpty);
        expect(step(20).speed, policy == .auto ? ['B'] : isEmpty);
      });
    }

    for (final (start, end, expected) in [
      (10.0, 20.0, true),
      (12.0, 18.0, true),
      (5.0, 25.0, true),
      (5.0, 15.0, true),
      (15.0, 30.0, true),
      (0.0, 10.0, false),
      (20.0, 30.0, false),
      (25.0, 40.0, false),
    ]) {
      test('A [10,20) 和 B [$start,$end) 重叠=$expected', () {
        final step = overlap(segments: [a, seg('B', start, end)])
          ..cmd(15, .undo);
        expect(step(15).protectedBy['B'], expected ? ['A'] : null);
      });
    }

    test('保护不会传给第三个片段', () {
      final step = review(segments: [a, b, seg('C', 25, 40)]);
      expect(step(16).protectedBy, {
        'B': ['A'],
      });
      expect(step(20).protectedBy, isEmpty);
      expect(step(26).speed, unorderedEquals(['B', 'C']));
    });

    test('多个撤销一起生效，和片段顺序无关', () {
      final segments = [a, seg('B', 12, 25), seg('C', 8, 30)];
      for (final order in [
        segments,
        [segments[2], segments[0], segments[1]],
        segments.reversed.toList(),
      ]) {
        final step = overlap(segments: order)
          ..cmd(15, .undo)
          ..call(10, RuleEvent.handoff)
          ..cmd(15, .undo, 'B')
          ..call(12, RuleEvent.handoff);
        final both = step(15);
        expect(both.protectedBy['C'], ['A', 'B']);
        expect(both.speed, isEmpty);
        expect(step(20).protectedBy['C'], ['B']);
        expect(step(25).speed, ['C']);
      }
    });

    for (final (name, segments) in [
      ('变短', [seg('A', 10, 14), b]),
      ('消失', [b]),
    ]) {
      test('回看的片段$name后放开重叠片段', () {
        final step = review()..call(16);
        final plan = step(
          16,
          RuleEvent.data,
          (i) => i.copyWith(segments: segments),
        );
        expect(plan.speed, ['B']);
      });
    }

    test('撤销的跳转失败时不会一直保护下去', () {
      final step = overlap()..call(22);
      expect(step.cmd(22, .undo).speed, isEmpty);
      expect(step(22).speed, ['B']);
    });

    test('撤销静音只保护静音，要求移动进度时保护跳过', () {
      final step = overlap(
        segments: [
          a.copyWith(action: .mute),
          b.copyWith(action: .mute),
          seg('C', 15, 30),
        ],
      )..call(16);
      final undo = step.cmd(16, .undo);
      expect(undo.seek, isNull);
      expect(undo.mute, isEmpty);
      expect(undo.speed, ['C']);
      expect(step(20).mute, ['B']);
      final forced = step.cmd(16, .undo, 'A', true);
      expect(forced.protectedBy, {
        'C': ['A'],
      });
      expect(forced.seek?.time, 10);
    });
  });

  group('暂停后恢复', () {
    for (final action in ResumeAction.values) {
      test('暂停时进入的片段，恢复后 ${action.name}', () {
        final step = session(
          segments: [seg('A', 10, 30)],
          resumeAction: action,
        )..call(0, RuleEvent.pause, pausedInput);
        step(15, RuleEvent.seek, pausedInput);
        final resumed = step(15, RuleEvent.resume);
        expect(resumed.seek?.time, action == .resume ? 30 : null);
        expect(resumed.cards['A']!.phase, CardPhase.pending);
        expect(resumed.cards['A']!.deadline, 30);
      });

      test('正在快进时暂停，恢复后 ${action.name}', () {
        final step = session(
          segments: [seg('A', 10, 30)],
          speedUp: true,
          speedUpResumeAction: action,
          resumeAction: .manual,
        );
        expect(step(15).speed, ['A']);
        step(15, RuleEvent.pause, pausedInput);
        final result = step(15, RuleEvent.resume);
        expect(result.speed, action == .resume ? ['A'] : isEmpty);
        expect(
          result.cards['A']!.phase,
          action == .resume ? CardPhase.speeding : CardPhase.speedPaused,
        );
      });
    }

    test('手动只管这一次经过', () {
      final step = session(
        segments: [seg('A', 10, 30)],
        resumeAction: .manual,
      )..call(15, RuleEvent.time, pausedInput);
      expect(step(15).seek, isNull);
      expect(step(15, RuleEvent.resume).seek, isNull);
      expect(step(18, RuleEvent.seek).seek, isNull);
      step(35, RuleEvent.seek);
      expect(step(15, RuleEvent.seek).seek?.time, 30);
    });

    test('只是缓冲不算暂停', () {
      final step = session(
        segments: [seg('A', 10, 30)],
        speedUp: true,
        resumeAction: .manual,
        speedUpResumeAction: .manual,
      )..call(15);
      step(15, RuleEvent.pause, (i) => i.copyWith(waiting: true));
      expect(step(15, RuleEvent.resume).speed, ['A']);
    });

    test('暂停时点了继续快进，恢复后照做', () {
      final step = session(
        segments: [seg('A', 10, 30)],
        speedUp: true,
        resumeAction: .manual,
        speedUpResumeAction: .manual,
      )..call(15);
      step
        ..call(15, RuleEvent.pause, pausedInput)
        ..cmd(15, .pauseSpeed, 'A', false, pausedInput)
        ..cmd(15, .resumeSpeed, 'A', false, pausedInput)
        ..call(15, RuleEvent.time, pausedInput)
        ..call(15, RuleEvent.time, pausedInput);
      expect(step(15, RuleEvent.resume).speed, ['A']);
    });

    test('恢复偏好不推翻明确的取消', () {
      for (final event in const <RuleEvent>[
        CommandEvent(.dismiss, 'A'),
        CommandEvent(.deny, 'A'),
        UserRateEvent(['A']),
      ]) {
        final step = session(segments: [seg('A', 10, 30)], speedUp: true)
          ..call(15)
          ..call(15, RuleEvent.pause, pausedInput)
          ..call(15, event, pausedInput);
        expect(step(15, RuleEvent.resume).speed, isEmpty);
      }
    });

    test('重叠的片段各自按恢复偏好处理', () {
      final step = session(
        resumeAction: .manual,
        segments: [seg('A', 10, 30), seg('B', 15, 40)],
      )..call(20, RuleEvent.time, pausedInput);
      final result = step(20, RuleEvent.resume);
      expect(result.seek, isNull);
      expect(result.cards.values.map((c) => c.phase), [
        CardPhase.pending,
        CardPhase.pending,
      ]);
    });
  });

  group('倍速和静音的恢复', () {
    PlaybackState next(
      PlaybackState current, {
      bool active = true,
      bool canRun = true,
      double rate = 4,
    }) => transitionPlayback(
      current,
      speed: active,
      mute: active,
      retainSpeed: active,
      retainMute: active,
      canRun: canRun,
      configuredRate: rate,
    );

    for (final muted in [false, true]) {
      test('结束后回到原来的倍速和静音=$muted', () {
        final original = PlaybackState(rate: 1.5, muted: muted);
        final running = next(original);
        expect((running.rate, running.muted), (4, true));
        // 暂停时保留已经生效的，不启动新的
        expect(next(running, canRun: false, rate: 8), running);
        expect(next(original, canRun: false), original);
        expect(next(running, active: false, canRun: false), original);
        expect(next(running, active: false), original);
      });
    }

    test('用户中途改了倍速、取消了静音，就不再恢复', () {
      final owned = next(const PlaybackState(rate: 1, muted: false));
      final changed = PlaybackState(
        rate: 2,
        muted: false,
        speed: owned.speed,
        mute: owned.mute,
      );
      expect(
        next(changed, active: false),
        const PlaybackState(rate: 2, muted: false),
      );
    });

    test('快进倍速不低于原来的倍速', () {
      expect(speedUpTarget(1, 2), 2);
      expect(speedUpTarget(3, 2), 3);
      expect(speedUpTarget(2, 2), 4);
      expect(speedUpTarget(1, 100), 16);
    });
  });

  group('卡片主按钮', () {
    for (final (phase, automatic, forceSeek, kind) in [
      (CardPhase.preview, true, false, CommandKind.deny),
      (CardPhase.preview, false, false, CommandKind.allow),
      (CardPhase.preview, true, true, CommandKind.allow),
      (CardPhase.pending, false, false, CommandKind.skip),
      (CardPhase.speeding, true, false, CommandKind.skip),
      (CardPhase.speedPaused, false, false, CommandKind.skip),
      (CardPhase.completed, false, false, CommandKind.undo),
      (CardPhase.muted, true, false, CommandKind.undo),
      (CardPhase.muted, true, true, CommandKind.skip),
    ]) {
      test('${phase.name} 自动=$automatic 移动进度=$forceSeek → ${kind.name}', () {
        final action = primaryAction(
          'A',
          phase: phase,
          automatic: automatic,
          forceSeek: forceSeek,
        );
        expect(
          (action.kind, action.id, action.forceSeek),
          (
            kind,
            'A',
            forceSeek,
          ),
        );
      });
    }
  });
}
