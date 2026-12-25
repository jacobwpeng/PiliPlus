import 'package:PiliPlus/pages/sponsor_block/skip_runtime.dart';
import 'package:PiliPlus/utils/skip_rules/engine.dart';
import 'package:flutter_test/flutter_test.dart';

/// 假播放器：时间由测试推进，跳转可以延迟、失败或没有反应
class FakePlayer implements SkipHost {
  FakePlayer(this.segments, [SkipOptions options = const SkipOptions()]) {
    runtime = SkipRuntime(this, options, clock: () => clock);
  }

  late final SkipRuntime runtime;
  List<RuleSegment> segments;

  /// 墙上时间
  Duration clock = .zero;

  /// 播放位置，秒
  double position = 0;
  bool playing = true;
  bool completed = false;

  /// 跳转多久以后到，null 表示一直不到
  double? seekDelay = 0;
  bool seekThrows = false;

  /// 落点和目标差多少
  double seekError = 0;
  (double at, double target)? _seek;

  final List<double> seeks = [];
  final List<List<String>> skipped = [];
  final List<(String, double)> finished = [];
  int failures = 0;
  RulePlan? plan;

  @override
  double skipRate = 1;
  @override
  double skipMaxRate = 16;
  @override
  bool skipRateBusy = false;
  @override
  bool skipMuted = false;
  @override
  bool skipDisabled = false;
  @override
  bool skipOnHold = false;
  @override
  bool skipWaiting = false;

  double get _now => clock.inMicroseconds / 1e6;

  @override
  List<RuleSegment> get skipSegments => segments;
  @override
  Duration get skipPosition => Duration(microseconds: (position * 1e6).round());
  @override
  bool get skipPaused => !playing;
  @override
  bool get skipCompleted => completed;
  @override
  Future<void>? skipSeekTo(Duration position) async {
    final target = position.inMilliseconds / 1000;
    seeks.add(target);
    if (seekThrows) throw StateError('seek');
    if (seekDelay case final delay?) {
      _seek = (_now + delay, target + seekError);
    }
  }

  @override
  void skipSetRate(double rate) => skipRate = rate;
  @override
  void skipSetMuted(bool muted) => skipMuted = muted;
  @override
  void onSkipPlan(RulePlan plan) => this.plan = plan;
  @override
  void onSkipped(RuleSeek seek, double from, {required bool byUser}) =>
      skipped.add(seek.ids);
  @override
  void onSkipFailed(RuleSeek seek) => failures++;
  @override
  void onSegmentFinished(String id, double saved) => finished.add((id, saved));

  /// 播放 [seconds] 秒，每 0.05 秒报告一次位置
  void run(double seconds) {
    const step = 0.05;
    for (var i = 0; i < (seconds / step).round(); i++) {
      clock += const Duration(milliseconds: 50);
      if (_seek case (final at, final target) when at <= _now) {
        position = target;
        _seek = null;
      } else if (playing) {
        position += step * skipRate;
      }
      runtime.onPosition(skipPosition);
    }
  }

  void userSeek(double to) {
    position = to;
    runtime.onPosition(skipPosition);
  }

  void setPlaying(bool value) {
    playing = value;
    runtime.onStatus();
  }

  CardPhase? phase(String id) => plan?.cards[id]?.phase;
}

RuleSegment seg(
  String id,
  double start,
  double end, {
  SkipPolicy policy = .auto,
  SegmentAction action = .skip,
}) => RuleSegment(
  id: id,
  start: start,
  end: end,
  policy: policy,
  action: action,
);

void main() {
  test('放到片段就跳一次，跳转慢时不重复跳', () {
    final p = FakePlayer([seg('A', 2, 30)])
      ..seekDelay = 1.5
      ..run(6);
    expect(p.seeks, [30]);
    expect(p.skipped, [
      ['A'],
    ]);
    expect(p.phase('A'), CardPhase.completed);
    expect(p.position, greaterThan(30));
  });

  test('跳转落点略早于片段结尾时不会再跳', () {
    final p = FakePlayer([seg('A', 2, 30)])
      ..seekError = -0.4
      ..run(5);
    expect(p.seeks, [30]);
    expect(p.phase('A'), CardPhase.completed);
  });

  test('撤销回到开头，把片段看完也不再跳', () {
    final p = FakePlayer([seg('A', 2, 10)])..run(4);
    p
      ..runtime.command(const CommandEvent(.undo, 'A'))
      ..run(9);
    expect(p.seeks, [10, 2]);
    expect(p.position, greaterThan(10));
    // 拖回去算新的一次经过
    p
      ..userSeek(5)
      ..run(1);
    expect(p.seeks.last, 10);
  });

  test('跳转一直不到时放弃，改为手动，不反复重试', () {
    final p = FakePlayer([seg('A', 2, 60)])
      ..seekDelay = null
      ..run(20);
    expect(p.seeks, [60]);
    expect(p.failures, 1);
    expect(p.phase('A'), CardPhase.pending);
  });

  test('跳转报错时提示一次，改为手动', () async {
    final p = FakePlayer([seg('A', 2, 60)])
      ..seekThrows = true
      ..run(2.2);
    await pumpEventQueue();
    p.run(5);
    expect(p.failures, 1);
    expect(p.seeks, [60]);
  });

  test('等跳转时用户拖到别处，以用户的为准', () {
    final p = FakePlayer([seg('A', 2, 60)])
      ..seekDelay = null
      ..run(2.2)
      ..userSeek(100)
      ..run(1);
    expect(p.failures, 0);
    expect(p.skipped, isEmpty);
    expect(p.phase('A'), isNull);
  });

  test('片段到视频结尾，跳过去直接播完也算成功', () {
    final p = FakePlayer([seg('A', 2, 60)])
      ..seekDelay = null
      ..run(2.2);
    p
      ..completed = true
      ..setPlaying(false);
    expect(p.skipped, [
      ['A'],
    ]);
  });

  test('关掉「拖进片段也跳过」时，能分清播到和拖到', () {
    const options = SkipOptions(skipOnEntry: false);
    final dragged = FakePlayer([seg('A', 20, 30)], options)
      ..run(1)
      ..userSeek(25)
      ..run(1);
    expect(dragged.seeks, isEmpty);
    expect(dragged.phase('A'), CardPhase.pending);

    final played = FakePlayer([seg('A', 20, 30)], options)
      ..skipRate = 3
      ..run(8);
    expect(played.seeks, [30]);
  });

  group('快进', () {
    const options = SkipOptions(speedUp: true, speedUpRate: 4);

    test('放完恢复原来的倍速，并算出省下的时间', () {
      final p = FakePlayer([seg('A', 2, 10)], options)
        ..skipRate = 1.5
        ..run(2);
      expect(p.skipRate, 4);
      p.run(3);
      expect(p.skipRate, 1.5);
      expect(p.seeks, isEmpty);
      expect(p.finished.single.$1, 'A');
      expect(p.finished.single.$2, closeTo(8 * (1 - 1.5 / 4), 0.01));
    });

    test('不超过播放器支持的倍速', () {
      final p = FakePlayer([seg('A', 2, 10)], options)
        ..skipMaxRate = 2
        ..run(3);
      expect(p.skipRate, 2);
    });

    test('已经是最高倍速时改为直接跳过', () {
      final p = FakePlayer([seg('A', 2, 10)], options)
        ..skipMaxRate = 2
        ..skipRate = 2
        ..run(2);
      expect(p.seeks, [10]);
      expect(p.skipRate, 2);
    });

    test('用户改了倍速就不再快进，也不改回去', () {
      final p = FakePlayer([seg('A', 2, 60)], options)..run(4);
      expect(p.skipRate, 4);
      p.skipRate = 1.25;
      p.run(3);
      expect(p.skipRate, 1.25);
      expect(p.phase('A'), CardPhase.speedPaused);
    });

    test('长按倍速期间不动倍速，松手后再恢复', () {
      final p = FakePlayer([seg('A', 2, 10)], options)..run(3.5);
      expect(p.skipRate, 4);
      p
        ..skipRateBusy = true
        ..skipRate = 8
        ..run(2);
      expect(p.position, greaterThan(10));
      expect(p.skipRate, 8);
      p
        ..skipRateBusy = false
        ..skipRate = 4
        ..run(0.5);
      expect(p.skipRate, 1);
    });

    test('暂停时保留，换视频时恢复', () {
      final p = FakePlayer([seg('A', 2, 60)], options)..run(3);
      p.setPlaying(false);
      expect(p.skipRate, 4);
      p.setPlaying(true);
      expect(p.skipRate, 4);
      p.runtime.reset();
      expect(p.skipRate, 1);
    });

    test('点「跳过」立即跳走并恢复倍速', () {
      final p = FakePlayer([seg('A', 2, 60)], options)..run(3);
      p
        ..runtime.command(const CommandEvent(.skip, 'A', forceSeek: true))
        ..run(1);
      expect(p.seeks, [60]);
      expect(p.skipRate, 1);
    });
  });

  group('静音', () {
    test('只静音不跳，放完恢复', () {
      final p = FakePlayer([seg('M', 2, 5, action: .mute)])..run(3);
      expect(p.skipMuted, isTrue);
      expect(p.seeks, isEmpty);
      p.run(3);
      expect(p.skipMuted, isFalse);
      expect(p.finished, [('M', 0)]);
    });

    test('原来就是静音的，放完仍是静音', () {
      final p = FakePlayer([seg('M', 2, 5, action: .mute)])
        ..skipMuted = true
        ..run(7);
      expect(p.skipMuted, isTrue);
    });

    test('用户取消静音后不再静音', () {
      final p = FakePlayer([seg('M', 2, 20, action: .mute)])..run(4);
      p
        ..skipMuted = false
        ..run(3);
      expect(p.skipMuted, isFalse);
    });
  });

  test('跳过前先预告，取消后不跳', () {
    final p = FakePlayer(
      [seg('A', 5, 30)],
      const SkipOptions(previewLead: 3),
    )..run(3);
    expect(p.phase('A'), CardPhase.preview);
    p
      ..runtime.command(const CommandEvent(.deny, 'A'))
      ..run(4);
    expect(p.seeks, isEmpty);
  });

  test('UP 主信息没加载时先不处理，加载后按白名单', () {
    final p = FakePlayer([seg('A', 2, 30)])
      ..skipOnHold = true
      ..run(3);
    expect(p.seeks, isEmpty);
    p
      ..skipOnHold = false
      ..skipDisabled = true
      ..run(3);
    expect(p.seeks, isEmpty);
    expect(p.plan!.cards, isEmpty);
  });

  test('打开时已经跳过开头，仍给出撤销', () {
    final p = FakePlayer([seg('A', 0, 30)])
      ..position = 30
      ..runtime.markApplied(['A'])
      ..run(1);
    expect(p.seeks, isEmpty);
    expect(p.phase('A'), CardPhase.completed);
    p.runtime.command(const CommandEvent(.undo, 'A'));
    expect(p.seeks, [0]);
  });

  test('在缓冲但位置还在走时照常处理', () {
    final p = FakePlayer([seg('A', 2, 30)])
      ..skipWaiting = true
      ..run(4);
    expect(p.seeks, [30]);
  });
}
