// 跳过规则引擎的数据类型。
//
// 移植自 BiliFlashDrop / BilibiliSponsorBlock 的 src/content/skipRules/types.ts
// （GPL-3.0），见 THIRD_PARTY_NOTICES.md。
//
// 这里只有值：不读设置、不碰播放器、没有计时器和网络，方便单元测试。

/// 某个片段默认怎么处理。
enum SkipPolicy {
  /// 自动处理（跳过、快进或静音）
  auto,

  /// 显示卡片，由用户点
  manual,

  /// 只在进度条上标出来
  mark,

  /// 完全忽略
  ignore,
}

enum SegmentAction { skip, mute, poi, full }

enum CardPhase { preview, pending, speeding, speedPaused, muted, completed }

/// 用户为什么不让这一次经过自动处理。
enum VisitExclusion { dismiss, cancel, undo, pauseSpeed, userRate }

enum VisitManual { mute, speed }

enum ResumeFrom { pending, speed, explicit }

enum ResumeAction {
  /// 恢复播放后继续按分类设置处理
  resume,

  /// 恢复播放后这一次改为手动
  manual,
}

class PolicySettings {
  const PolicySettings({
    this.autoSkipOnMusicVideos = false,
    this.manualSkipOnFullVideo = false,
    this.muteSegments = true,
    this.minDuration = 0,
  });

  final bool autoSkipOnMusicVideos;
  final bool manualSkipOnFullVideo;
  final bool muteSegments;

  /// 秒
  final double minDuration;
}

class RuleSegment {
  const RuleSegment({
    required this.id,
    required this.start,
    required this.end,
    required this.policy,
    this.action = SegmentAction.skip,
    this.category,
    this.hidden = false,
    this.onceDone = false,
  });

  final String id;

  /// 秒
  final double start;
  final double end;
  final SkipPolicy policy;
  final SegmentAction action;
  final String? category;

  /// 用户点过反对票等原因而隐藏
  final bool hidden;

  /// 「跳过一次」的片段已经处理过了，之后只给手动入口
  final bool onceDone;

  bool contains(double time) => time >= start && time < end;

  bool overlaps(RuleSegment other) => start < other.end && other.start < end;

  RuleSegment copyWith({
    SkipPolicy? policy,
    SegmentAction? action,
    double? start,
    double? end,
  }) => RuleSegment(
    id: id,
    start: start ?? this.start,
    end: end ?? this.end,
    policy: policy ?? this.policy,
    action: action ?? this.action,
    category: category,
    hidden: hidden,
    onceDone: onceDone,
  );
}

/// 一个片段的一次经过：从进入到离开。
class Visit {
  Visit({
    required this.start,
    required this.end,
    this.number = 0,
    this.inside = false,
    this.entered = false,
    this.auto = true,
    this.excluded,
  });

  int number;
  bool inside;
  bool entered;

  /// 这次经过允许自动处理
  bool auto;

  /// 综合分类设置、用户操作和重叠限制后，是否自动处理
  bool automatic = false;
  VisitManual? manual;
  ResumeFrom? resumeFrom;
  VisitExclusion? excluded;

  /// 用户在这次经过里明确要求处理，不受别的片段「回看」的保护限制
  bool overlapOverride = false;
  CardPhase? phase;
  double start;
  double end;

  bool contains(double time) => time >= start && time < end;

  Visit copy() =>
      Visit(
          start: start,
          end: end,
          number: number,
          inside: inside,
          entered: entered,
          auto: auto,
          excluded: excluded,
        )
        ..automatic = automatic
        ..manual = manual
        ..resumeFrom = resumeFrom
        ..overlapOverride = overlapOverride
        ..phase = phase;
}

class RuleState {
  RuleState({
    this.time,
    Map<String, Visit>? visits,
    Map<String, SegmentAction>? reviews,
  }) : visits = visits ?? {},
       reviews = reviews ?? {};

  final double? time;
  final Map<String, Visit> visits;

  /// 用户撤销后正在回看的片段，按片段 ID 记录
  final Map<String, SegmentAction> reviews;
}

sealed class RuleEvent {
  const RuleEvent();

  static const time = SimpleEvent(SimpleEventKind.time);
  static const seek = SimpleEvent(SimpleEventKind.seek);
  static const resume = SimpleEvent(SimpleEventKind.resume);
  static const data = SimpleEvent(SimpleEventKind.data);
  static const pause = SimpleEvent(SimpleEventKind.pause);

  /// 撤销的跳转已完成
  static const handoff = SimpleEvent(SimpleEventKind.handoff);
}

enum SimpleEventKind { time, seek, resume, data, pause, handoff }

class SimpleEvent extends RuleEvent {
  const SimpleEvent(this.kind);
  final SimpleEventKind kind;
}

enum CommandKind { dismiss, undo, skip, pauseSpeed, resumeSpeed, allow, deny }

/// 用户对某个片段的操作
class CommandEvent extends RuleEvent {
  const CommandEvent(this.kind, this.id, {this.forceSeek = false});
  final CommandKind kind;
  final String id;

  /// 静音片段默认只开关静音，这里要求真的移动进度
  final bool forceSeek;
}

/// 跳过已经执行成功
class AppliedEvent extends RuleEvent {
  const AppliedEvent(this.ids);
  final List<String> ids;
}

/// 快进时用户自己改了倍速
class UserRateEvent extends RuleEvent {
  const UserRateEvent(this.ids);
  final List<String> ids;
}

class RuleInput {
  const RuleInput({
    required this.time,
    required this.segments,
    this.settings = const PolicySettings(),
    this.fullVideoCategories = const {},
    this.hasMusic = false,
    this.paused = false,
    this.waiting = false,
    this.disabled = false,
    this.speedUp = false,
    this.skipOnEntry = true,
    this.resumeAction = ResumeAction.resume,
    this.speedUpResumeAction = ResumeAction.resume,
    this.previewLead = 0,
  });

  final PolicySettings settings;
  final Set<String> fullVideoCategories;
  final bool hasMusic;

  /// 当前播放位置，秒
  final double time;
  final bool paused;
  final bool waiting;

  /// 这个视频不处理（例如 UP 主在白名单里）
  final bool disabled;

  /// 用快进代替跳过
  final bool speedUp;

  /// 拖进片段里时也自动处理
  final bool skipOnEntry;
  final ResumeAction resumeAction;
  final ResumeAction speedUpResumeAction;

  /// 提前多少秒显示预告，0 为不显示
  final double previewLead;
  final List<RuleSegment> segments;

  bool get canRun => !paused && !waiting;

  RuleInput withSegments(List<RuleSegment> segments) => copyWith(
    segments: segments,
  );

  RuleInput copyWith({
    double? time,
    List<RuleSegment>? segments,
    PolicySettings? settings,
    Set<String>? fullVideoCategories,
    bool? hasMusic,
    bool? paused,
    bool? waiting,
    bool? disabled,
    bool? speedUp,
    bool? skipOnEntry,
    ResumeAction? resumeAction,
    ResumeAction? speedUpResumeAction,
    double? previewLead,
  }) => RuleInput(
    time: time ?? this.time,
    segments: segments ?? this.segments,
    settings: settings ?? this.settings,
    fullVideoCategories: fullVideoCategories ?? this.fullVideoCategories,
    hasMusic: hasMusic ?? this.hasMusic,
    paused: paused ?? this.paused,
    waiting: waiting ?? this.waiting,
    disabled: disabled ?? this.disabled,
    speedUp: speedUp ?? this.speedUp,
    skipOnEntry: skipOnEntry ?? this.skipOnEntry,
    resumeAction: resumeAction ?? this.resumeAction,
    speedUpResumeAction: speedUpResumeAction ?? this.speedUpResumeAction,
    previewLead: previewLead ?? this.previewLead,
  );
}

class RuleSeek {
  const RuleSeek({required this.time, required this.ids, required this.isUndo});
  final double time;
  final List<String> ids;
  final bool isUndo;
}

/// 给界面用的卡片，只从执行计划推导，不反过来影响播放
class RuleCard {
  const RuleCard({
    required this.visit,
    required this.phase,
    required this.automatic,
    this.deadline,
  });

  final int visit;
  final CardPhase phase;
  final bool automatic;

  /// 媒体时间，秒：预告到片段开始为止，进行中到片段结束为止。
  /// 完成的卡片没有，按显示时长消失
  final double? deadline;

  @override
  bool operator ==(Object other) =>
      other is RuleCard &&
      other.visit == visit &&
      other.phase == phase &&
      other.automatic == automatic &&
      other.deadline == deadline;

  @override
  int get hashCode => Object.hash(visit, phase, automatic, deadline);
}

class RulePlan {
  RulePlan({required this.state});

  final RuleState state;
  final Map<String, RuleCard> cards = {};
  RuleSeek? seek;

  /// 可以手动跳过去的精彩时刻
  String? poi;
  final List<String> speed = [];
  final List<String> mute = [];

  /// 暂停、缓冲时已经生效的快进、静音是否继续保留。不会启动新的
  bool retainSpeed = false;
  bool retainMute = false;

  /// 正在回看的片段保护了哪些别的片段。每次重新计算
  final Map<String, List<String>> protectedBy = {};
}
