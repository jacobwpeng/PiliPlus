import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:PiliPlus/utils/skip_rules/engine.dart';

/// [SkipRuntime] 操作的播放器，由 BlockMixin 实现
abstract interface class SkipHost {
  /// 当前视频的片段，每次计算时读取
  List<RuleSegment> get skipSegments;

  Duration get skipPosition;
  bool get skipPaused;
  bool get skipWaiting;
  bool get skipCompleted;

  /// 这个视频不处理，例如 UP 主在白名单里
  bool get skipDisabled;

  /// 还不知道要不要处理（UP 主信息还没加载），先等着
  bool get skipOnHold;

  double get skipRate;
  double get skipMaxRate;

  /// 正在长按倍速等，暂时不能动倍速，也不算用户改了倍速
  bool get skipRateBusy;
  bool get skipMuted;

  Future<void>? skipSeekTo(Duration position);
  void skipSetRate(double rate);
  void skipSetMuted(bool muted);

  /// 每次计算后更新卡片
  void onSkipPlan(RulePlan plan);

  /// 跳转已经到达。[from] 是跳之前的位置，秒
  void onSkipped(RuleSeek seek, double from, {required bool byUser});
  void onSkipFailed(RuleSeek seek);

  /// 快进或静音的片段放完了。[saved] 是快进省下的秒数
  void onSegmentFinished(String id, double saved);
}

class SkipOptions {
  const SkipOptions({
    this.policy = const PolicySettings(),
    this.speedUp = false,
    this.speedUpRate = 4,
    this.previewLead = 0,
    this.skipOnEntry = true,
    this.resumeAction = .resume,
    this.speedUpResumeAction = .resume,
  });

  final PolicySettings policy;
  final bool speedUp;
  final double speedUpRate;
  final double previewLead;
  final bool skipOnEntry;
  final ResumeAction resumeAction;
  final ResumeAction speedUpResumeAction;
}

/// 把规则引擎接到播放器上：从播放位置的变化里认出拖动、暂停和恢复，
/// 执行引擎算出的跳转、倍速和静音，并确认跳转真的到了。
class SkipRuntime {
  SkipRuntime(this._host, this.options, {Duration Function()? clock})
    : _clock = clock ?? _stopwatchClock();

  static Duration Function() _stopwatchClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final SkipHost _host;
  final SkipOptions options;
  final Duration Function() _clock;

  /// 跳转后等多久还没到就算失败，之后这次经过改为手动
  static const seekTimeout = Duration(seconds: 5);

  /// 刚改完倍速、静音时播放器可能还没更新，先不当成用户改的
  static const _settle = Duration(seconds: 1);

  RuleState _state = RuleState();
  ({double time, Duration at})? _last;
  bool? _paused;
  ({RuleSeek seek, double from, Duration at, bool byUser})? _pending;
  List<String> _applied = const [];

  ({double original, double target})? _speed;
  ({bool original})? _mute;
  Duration _controlledAt = .zero;

  bool get isSpeeding => _speed != null;

  static double _seconds(Duration d) => d.inMicroseconds / 1e6;

  /// 打开视频时已经从片段后面开始播了，第一次计算时按跳过处理
  void markApplied(List<String> ids) => _applied = ids;

  void onPosition(Duration position) {
    if (_host.skipOnHold) return;
    final time = _seconds(position);
    final now = _clock();

    if (_pending case final pending?) {
      switch (_checkPending(pending, time, now)) {
        case null:
          return;
        case true:
          _arrive(time);
          return;
        case false:
      }
    }

    final paused = _host.skipPaused;
    RuleEvent event = RuleEvent.time;
    var advancing = false;
    if (_last case final last?) {
      final gap = time - last.time;
      // 每秒最多算十次
      if (gap >= 0 && gap < 0.1 && paused == _paused) return;
      if (_isJump(gap, paused ? .zero : now - last.at)) {
        event = RuleEvent.seek;
      } else {
        advancing = gap > 0;
      }
    } else if (_applied.isNotEmpty) {
      event = AppliedEvent(_applied);
      _applied = const [];
    }
    _paused = paused;
    // 位置在走就不是在缓冲，不管播放器怎么报告
    _evaluate(time, event, waiting: !advancing && _host.skipWaiting);
  }

  /// 到了返回 true，不再等了返回 false，继续等返回 null
  bool? _checkPending(
    ({RuleSeek seek, double from, Duration at, bool byUser}) pending,
    double time,
    Duration now,
  ) {
    final target = pending.seek.time;
    final before = math.min(2.0, (target - pending.from).abs() / 2);
    if (time >= target - before && time <= target + 3) return true;
    if (now - pending.at > seekTimeout) {
      _pending = null;
      _host.onSkipFailed(pending.seek);
      // 不再自动重试，留一张卡片给用户点
      for (final id in pending.seek.ids) {
        _step(time, CommandEvent(.deny, id));
      }
      return false;
    }
    // 用户同时拖到了别的地方。跳转生效前视频可能还在往前放，那不算
    if (_isJump(time - pending.from, now - pending.at)) {
      _pending = null;
      return false;
    }
    return null;
  }

  /// 过了 [elapsed]，位置变了 [gap] 秒，是不是拖动
  bool _isJump(double gap, Duration elapsed) =>
      gap < -0.5 || gap > _seconds(elapsed) * math.max(1, _host.skipRate) + 1.5;

  void _arrive(double time) {
    final pending = _pending!;
    _pending = null;
    if (pending.seek.isUndo) {
      _evaluate(time, .handoff);
    } else {
      _host.onSkipped(pending.seek, pending.from, byUser: pending.byUser);
      _evaluate(time, AppliedEvent(pending.seek.ids));
    }
  }

  /// 播放、暂停、播完时调用
  void onStatus() {
    final paused = _host.skipPaused;
    if (_pending != null && _host.skipCompleted) {
      _arrive(_pending!.seek.time);
      return;
    }
    if (paused == _paused || _last == null || _host.skipOnHold) return;
    _paused = paused;
    if (_pending != null) return;
    _evaluate(_seconds(_host.skipPosition), paused ? .pause : .resume);
  }

  /// 片段、投票等数据变了
  void onData() {
    if (_last == null || _pending != null || _host.skipOnHold) return;
    _evaluate(_seconds(_host.skipPosition), .data);
  }

  /// 用户点了卡片或按了快捷键
  void command(CommandEvent event) {
    _pending = null;
    _evaluate(_seconds(_host.skipPosition), event);
  }

  RuleInput _input(double time, bool waiting) => RuleInput(
    time: time,
    segments: _host.skipSegments,
    settings: options.policy,
    paused: _host.skipPaused,
    waiting: waiting,
    disabled: _host.skipDisabled,
    // 已经是播放器的最高倍速时没法再快进，直接跳过
    speedUp:
        options.speedUp &&
        _host.skipMaxRate > (_speed?.original ?? _host.skipRate) + 0.05,
    skipOnEntry: options.skipOnEntry,
    resumeAction: options.resumeAction,
    speedUpResumeAction: options.speedUpResumeAction,
    previewLead: options.previewLead,
  );

  /// 只更新状态，不操作播放器
  void _step(double time, RuleEvent event) =>
      _state = evaluateRules(_state, _input(time, false), event).state;

  Iterable<String> _inPhase(CardPhase phase) => [
    for (final MapEntry(:key, :value) in _state.visits.entries)
      if (value.phase == phase) key,
  ];

  /// 快进、静音期间用户自己改了，以用户的为准
  void _yieldToUser(double time) {
    if (_clock() - _controlledAt < _settle) return;
    if (_speed case final speed?
        when !_host.skipRateBusy &&
            (_host.skipRate - speed.target).abs() > 0.01) {
      _speed = null;
      _step(time, UserRateEvent(_inPhase(.speeding).toList()));
    }
    if (_mute != null && !_host.skipMuted) {
      _mute = null;
      for (final id in _inPhase(.muted)) {
        _step(time, CommandEvent(.undo, id));
      }
    }
  }

  void _evaluate(double time, RuleEvent event, {bool waiting = false}) {
    _yieldToUser(time);
    final input = _input(time, waiting);
    final active = {
      for (final MapEntry(:key, :value) in _state.visits.entries)
        if (value.phase == .speeding || value.phase == .muted) key: value,
    };
    final speed = _speed;
    final plan = evaluateRules(_state, input, event);
    _state = plan.state;
    _last = (time: time, at: _clock());
    _applyPlayback(plan, input.canRun);

    for (final MapEntry(key: id, value: visit) in active.entries) {
      if (plan.state.visits[id]?.phase != .completed) continue;
      _host.onSegmentFinished(
        id,
        visit.phase == .speeding && speed != null
            ? (visit.end - visit.start) * (1 - speed.original / speed.target)
            : 0,
      );
    }
    if (plan.seek case final seek?) {
      _seek(seek, time, byUser: event is CommandEvent);
    }
    _host.onSkipPlan(plan);
  }

  void _seek(RuleSeek seek, double from, {required bool byUser}) {
    final pending = _pending = (
      seek: seek,
      from: from,
      at: _clock(),
      byUser: byUser,
    );
    final future = _host.skipSeekTo(
      Duration(milliseconds: (seek.time * 1000).round()),
    );
    if (future == null) return;
    unawaited(
      future.catchError((Object _) {
        if (_pending != pending) return;
        _pending = null;
        _host.onSkipFailed(seek);
        for (final id in seek.ids) {
          _step(from, CommandEvent(.deny, id));
        }
      }),
    );
  }

  void _applyPlayback(RulePlan plan, bool canRun) {
    final busy = _host.skipRateBusy;
    final rate = _host.skipRate;
    final muted = _host.skipMuted;
    final settling = _speed != null && _clock() - _controlledAt < _settle;
    final next = transitionPlayback(
      PlaybackState(
        // 刚设的倍速还没生效时，按已经生效算
        rate: settling ? _speed!.target : rate,
        muted: muted || (_mute != null && settling),
        speed: _speed,
        mute: _mute,
      ),
      speed: plan.speed.isNotEmpty,
      mute: plan.mute.isNotEmpty,
      retainSpeed: plan.retainSpeed,
      retainMute: plan.retainMute,
      canRun: canRun,
      configuredRate: options.speedUpRate,
      maxRate: _host.skipMaxRate,
    );
    // 长按倍速松手后会恢复成我们设的倍速，到那时再接着处理
    if (!busy) {
      final changed = next.speed != _speed;
      _speed = next.speed;
      if (changed && next.rate != rate) {
        _controlledAt = _clock();
        _host.skipSetRate(next.rate);
      }
    }
    final muteChanged = next.mute != _mute;
    _mute = next.mute;
    if (muteChanged && next.muted != muted) {
      _controlledAt = _clock();
      _host.skipSetMuted(next.muted);
    }
  }

  /// 把倍速和静音还给播放器
  void release() {
    if (_speed case final speed?) {
      _speed = null;
      if ((_host.skipRate - speed.target).abs() <= 0.01 ||
          _clock() - _controlledAt < _settle) {
        _host.skipSetRate(speed.original);
      }
    }
    if (_mute case final mute?) {
      _mute = null;
      if (_host.skipMuted) _host.skipSetMuted(mute.original);
    }
    _pending = null;
  }

  /// 换视频
  void reset() {
    release();
    _state = RuleState();
    _last = null;
    _paused = null;
    _applied = const [];
  }
}
