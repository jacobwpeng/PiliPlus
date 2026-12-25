import 'dart:async' show StreamSubscription, Timer;
import 'dart:math' as math;

import 'package:PiliPlus/common/widgets/dialog/simple_dialog_option.dart';
import 'package:PiliPlus/common/widgets/progress_bar/segment_progress_bar.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:PiliPlus/pages/sponsor_block/skip_card.dart';
import 'package:PiliPlus/pages/sponsor_block/skip_runtime.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/elapsed_time.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/skip_rules/danmaku_time.dart';
import 'package:PiliPlus/utils/skip_rules/engine.dart';
import 'package:PiliPlus/utils/skip_rules/uploader_rule.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:collection/collection.dart' show IterableExtension;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart' show SystemSound;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

mixin BlockConfigMixin {
  late final pgcSkipType = Pref.pgcSkipType;
  late final enablePgcSkip = pgcSkipType != SkipType.disable;
  late final enableSponsorBlock = Pref.enableSponsorBlock;
  late final enableBlock = enableSponsorBlock || enablePgcSkip;
  late final blockColor = Pref.blockColor;
  late final blockLimit = Pref.blockLimit * 1000;
  late final blockSettings = Pref.blockSettings;
  late final enableList = blockSettings
      .where((item) => item.second != SkipType.disable)
      .map((item) => item.first)
      .toSet();

  late final skipOptions = SkipOptions(
    policy: PolicySettings(
      autoSkipOnMusicVideos: Pref.blockMusicAuto,
      manualSkipOnFullVideo: Pref.blockFullManual,
      muteSegments: Pref.blockMute,
    ),
    speedUp: Pref.blockSpeedUp,
    speedUpRate: Pref.blockSpeedUpRate,
    previewLead: Pref.blockPreviewLead,
    skipOnEntry: Pref.blockSkipOnEntry,
    resumeAction: Pref.blockResumeManual ? .manual : .resume,
    speedUpResumeAction: Pref.blockSpeedResumeManual ? .manual : .resume,
  );
  late final blockUndoCard = Pref.blockUndoCard;
  late final blockCardDuration = Duration(
    milliseconds: (Pref.blockCardDuration * 1000).round(),
  );
  late final danmakuSkipMode = Pref.blockDmSkip;

  Color _getColor(SegmentType segment) => blockColor[segment.index];
}

mixin BlockMixin on GetxController implements SkipHost {
  BlockConfigMixin get blockConfig;
  StreamSubscription<Duration>? _blockListener;
  StreamSubscription<Duration>? get blockListener => _blockListener;
  StreamSubscription<bool>? _playingListener;
  Object? _initToken;
  late final List<SegmentModel> _segmentList = <SegmentModel>[];
  late final RxList<Segment> segmentProgressList = <Segment>[].obs;
  late final SkipRuntime _runtime = SkipRuntime(this, blockConfig.skipOptions);

  late final listKey = GlobalKey<AnimatedListState>();
  late final List<Object> listData = [];

  /// 卡片的自动消失
  final Map<Object, Timer> _cardTimers = {};

  /// 关掉或到时间消失的卡片，同一次经过的同一阶段不再显示
  final Map<String, (int, CardPhase)> _closedCards = {};
  final Set<int> _danmakuTargets = {};

  /// 用户从弹幕空降返回过，这个视频里不再自动跳
  bool _danmakuDeclined = false;
  bool _poiShown = false;

  RxString? get videoLabel => null;
  Player? get player;

  /// Position / buffer updates of the playing engine.
  Stream<Duration>? get positionStream => player?.stream.position;
  Stream<Duration>? get bufferStream => player?.stream.buffer;
  bool get autoPlay;
  int? get timeLength;
  bool get preInitPlayer;
  int get currPosInMilliseconds;
  bool get isFullScreen => false;

  bool get isUgc;
  bool get isFileSource => false;
  late final isBlock = isUgc || !blockConfig.enablePgcSkip;

  /// 能不能显示卡片，不能时用 Toast
  bool get hasSkipCards => false;

  /// 视频的 UP 主，还没加载出来时为 null
  int? get uploaderMid => null;

  List<UploaderRule> _uploaderRules = const [];

  UploaderRule? get uploaderRule {
    if (_uploaderRules.isEmpty) return null;
    final mid = uploaderMid;
    if (mid == null) return null;
    return _uploaderRules.firstWhereOrNull((e) => e.mid == mid);
  }

  bool get _useUploaderRules => blockConfig.enableSponsorBlock && isUgc;

  Set<String> _hidden = const {};

  // ---------------------------------------------------------------------------
  // SkipHost
  // ---------------------------------------------------------------------------

  static const _introId = 'uploader-intro';
  bool _introDone = false;

  @override
  List<RuleSegment> get skipSegments => [
    for (final item in _segmentList)
      item.toRule(hidden: _hidden.contains(item.uuid)),
    if (uploaderRule
        case UploaderRule(
          :final introSeconds,
          whitelisted: false,
        )
        when introSeconds > 0)
      RuleSegment(
        id: _introId,
        start: 0,
        end: introSeconds,
        policy: .auto,
        onceDone: _introDone,
      ),
  ];

  @override
  Duration get skipPosition => Duration(milliseconds: currPosInMilliseconds);

  @override
  bool get skipPaused => !(player?.state.playing ?? false);

  @override
  bool get skipWaiting => player?.state.buffering ?? false;

  @override
  bool get skipCompleted => player?.state.completed ?? false;

  @override
  bool get skipDisabled => uploaderRule?.whitelisted ?? false;

  /// 设了 UP 主规则时，等 UP 主信息加载出来再处理；一直没有就不等了
  ElapsedTime? _holdSince;

  @override
  bool get skipOnHold {
    if (!_useUploaderRules || _uploaderRules.isEmpty || uploaderMid != null) {
      return false;
    }
    return (_holdSince ??= ElapsedTime()).elapsed < const Duration(seconds: 6);
  }

  @override
  double get skipRate => player?.state.rate ?? 1;

  @override
  double get skipMaxRate => 16;

  @override
  bool get skipRateBusy => false;

  double? _volumeBeforeMute;

  @override
  bool get skipMuted => _volumeBeforeMute != null;

  @override
  Future<void>? skipSeekTo(Duration position) => onSeek(position);

  @override
  void skipSetRate(double rate) => player?.setRate(rate);

  @override
  void skipSetMuted(bool muted) {
    final player = this.player;
    if (player == null) return;
    if (muted) {
      _volumeBeforeMute = player.state.volume;
      player.setVolume(0);
    } else if (_volumeBeforeMute case final volume?) {
      _volumeBeforeMute = null;
      // 静音期间用户调过音量就不动
      if (player.state.volume == 0) player.setVolume(volume);
    }
  }

  SegmentModel? _segment(String id) =>
      _segmentList.firstWhereOrNull((e) => e.id == id);

  String _titleOf(String id) =>
      id == _introId ? '片头' : _segment(id)?.segmentType.shortTitle ?? '片段';

  @override
  void onSkipped(RuleSeek seek, double from, {required bool byUser}) {
    _onApplied(
      seek.ids,
      saved: math.max(0, seek.time - from),
      silent: !byUser && _showsUndo,
    );
  }

  @override
  void onSkipFailed(RuleSeek seek) => _showBlockToast(
    seek.isUndo ? '跳转失败' : '${_titleOf(seek.ids.first)}片段跳过失败',
  );

  @override
  void onSegmentFinished(String id, double saved) =>
      _onApplied([id], saved: saved, silent: true);

  bool get _showsUndo => hasSkipCards && blockConfig.blockUndoCard;

  /// 片段处理完了。[silent]：不提示，例如已经有能撤销的卡片
  void _onApplied(
    List<String> ids, {
    required double saved,
    bool silent = false,
  }) {
    var isPoi = false;
    for (final id in ids) {
      if (id == _introId) {
        _introDone = true;
        continue;
      }
      final item = _segment(id);
      if (item == null) continue;
      item.hasSkipped = true;
      isPoi |= item.isPoi;
      if (isBlock && item.uuid.isNotEmpty && Pref.blockTrack) {
        SponsorBlock.viewedVideoSponsorTime(item.uuid);
      }
    }
    if (isPoi) {
      _showBlockToast('已跳至精彩时刻');
      return;
    }
    if (saved > 0) {
      GStorage.setting.putAll({
        SettingBoxKey.blockSkipCount: Pref.blockSkipCount + ids.length,
        SettingBoxKey.blockSavedSeconds: Pref.blockSavedSeconds + saved,
      });
    }
    if (Pref.blockSound) {
      SystemSound.play(PlatformUtils.isMobile ? .click : .alert);
    }
    if (!silent && autoPlay && Pref.blockToast) {
      _showBlockToast('已跳过${ids.map(_titleOf).toSet().join('、')}片段');
    }
  }

  // ---------------------------------------------------------------------------
  // 卡片
  // ---------------------------------------------------------------------------

  @override
  void onSkipPlan(RulePlan plan) {
    if (!hasSkipCards) return;
    _closedCards.removeWhere((id, closed) {
      final card = plan.cards[id];
      return card == null || (card.visit, card.phase) != closed;
    });

    bool visible(String id, RuleCard card) =>
        !_closedCards.containsKey(id) &&
        (card.phase != .completed ||
            (_showsUndo && _segment(id)?.actionType != .mute));

    for (final item in listData.whereType<SegmentCard>().toList()) {
      final card = plan.cards[item.id];
      if (card == null || !visible(item.id, card)) {
        removeCard(item);
      } else if (card != item.card.value) {
        final phaseChanged = card.phase != item.phase;
        item.card.value = card;
        if (phaseChanged) _startCardTimer(item);
      }
    }
    final shown = {
      for (final item in listData)
        if (item is SegmentCard) item.id,
    };
    for (final MapEntry(key: id, value: card) in plan.cards.entries) {
      if (shown.contains(id) || !visible(id, card)) continue;
      final item = SegmentCard(
        id,
        _titleOf(id),
        card,
        speedUp: blockConfig.skipOptions.speedUp,
      );
      _insertCard(item);
      _startCardTimer(item);
    }

    if (plan.poi case final id? when !_poiShown) {
      _poiShown = true;
      if (_segment(id) case final segment?) onAddItem(PoiCard(segment));
    }
  }

  /// 预告、快进和静音的卡片一直显示到阶段变化，其余的过几秒消失
  void _startCardTimer(SegmentCard item) {
    _cardTimers.remove(item)?.cancel();
    switch (item.phase) {
      case .preview || .speeding || .muted:
        break;
      case .pending || .speedPaused || .completed:
        _cardTimers[item] = Timer(blockConfig.blockCardDuration, () {
          _closedCards[item.id] = (item.card.value.visit, item.phase);
          removeCard(item);
        });
    }
  }

  void _insertCard(Object item) {
    listData.insert(0, item);
    listKey.currentState?.insertItem(0);
  }

  void onAddItem(Object item) {
    if (listData.contains(item)) return;
    _insertCard(item);
    _cardTimers[item] = Timer(
      blockConfig.blockCardDuration,
      () => removeCard(item),
    );
  }

  void removeCard(Object item) {
    _cardTimers.remove(item)?.cancel();
    final index = listData.indexOf(item);
    if (index == -1) return;
    listData.removeAt(index);
    listKey.currentState?.removeItem(
      index,
      (context, animation) => buildItem(item, animation),
    );
  }

  /// 用户划掉卡片：这一次不再处理
  void onDismissCard(Object item) {
    // 一次划动会触发很多次
    if (!listData.contains(item)) return;
    if (item is SegmentCard && item.phase != .completed) {
      _runtime.command(CommandEvent(.dismiss, item.id));
    } else if (item is SegmentCard) {
      _closedCards[item.id] = (item.card.value.visit, item.phase);
    }
    removeCard(item);
  }

  void onTapCard(SkipCard item) {
    switch (item) {
      case SegmentCard():
        _runtime.command(item.action);
      case PoiCard(:final segment):
        removeCard(item);
        _runtime.command(CommandEvent(.skip, segment.id));
      case JumpCard(:final target, :final isBack):
        removeCard(item);
        final from = _seconds(skipPosition);
        onSeek(_duration(target));
        if (isBack) {
          _danmakuDeclined = true;
        } else {
          onAddItem(JumpCard(from, isBack: true));
        }
    }
  }

  /// 快捷键：处理最新的一张卡片；刚跳过的则撤销
  bool onSkipShortcut() {
    final cards = listData.whereType<SkipCard>();
    final card = cards.firstWhereOrNull(
      (e) => e is! SegmentCard || e.phase != .completed,
    );
    if (card is SegmentCard) {
      _runtime.command(CommandEvent(.skip, card.id, forceSeek: true));
      return true;
    }
    final item = card ?? cards.firstOrNull;
    if (item == null) return false;
    onTapCard(item);
    return true;
  }

  Widget buildItem(Object item, Animation<double> animation) =>
      const SizedBox.shrink();

  void _clearSkipCards() {
    listData.whereType<SkipCard>().toList().forEach(removeCard);
    _closedCards.clear();
    _danmakuTargets.clear();
    _danmakuDeclined = false;
    _poiShown = false;
  }

  // ---------------------------------------------------------------------------
  // 弹幕空降
  // ---------------------------------------------------------------------------

  static double _seconds(Duration d) => d.inMilliseconds / 1000;
  static Duration _duration(double seconds) =>
      Duration(milliseconds: (seconds * 1000).round());

  /// 屏幕上出现了一条弹幕，里面写了时间就给出跳转
  void onDanmakuShown(String text) {
    final mode = blockConfig.danmakuSkipMode;
    if (mode == .off || !blockConfig.enableSponsorBlock || skipDisabled) {
      return;
    }
    final now = _seconds(skipPosition);
    final target = DanmakuTime.parseTarget(text, now);
    final duration = (timeLength ?? 0) / 1000;
    if (target == null || target < now + 5 || target > duration) return;
    // 附近已经有标注的片段，以标注为准
    if (_segmentList.any(
      (e) =>
          !e.isFull &&
          !e.isPoi &&
          e.segment.$1 <= (now + 5) * 1000 &&
          e.segment.$2 >= (now - 5) * 1000,
    )) {
      return;
    }
    // 热门视频里会同时飘过很多不同的时间，一次只给一个，也不连着跳
    if (listData.any((e) => e is JumpCard)) return;
    // 很多人会发同一个时间，差一两秒的也算
    if (_danmakuTargets.any((e) => (e - target).abs() <= 3)) return;
    _danmakuTargets.add(target.round());
    if (mode == .auto && !_danmakuDeclined) {
      onSeek(_duration(target));
      _showBlockToast('弹幕空降至 ${DurationUtils.formatDuration(target.round())}');
      if (hasSkipCards) onAddItem(JumpCard(now, isBack: true));
    } else if (hasSkipCards) {
      onAddItem(JumpCard(target));
    }
  }

  // ---------------------------------------------------------------------------
  // 数据和监听
  // ---------------------------------------------------------------------------

  Future<void> querySponsorBlock({
    required String bvid,
    required int cid,
  }) async {
    resetBlock();

    final generation = _generation;
    final result = await SponsorBlock.getSkipSegments(bvid: bvid, cid: cid);
    // 等的时候换了视频
    if (generation != _generation) return;
    switch (result) {
      case Success<List<SegmentItemModel>>(:final response):
        handleSBData(response);
      case Error(:final code) when code != 404:
        if (kDebugMode) {
          result.toast();
        }
      default:
    }
  }

  /// 换视频时加一，之前发出的请求作废
  int _generation = 0;

  bool get _hasRules => _segmentList.isNotEmpty || _uploaderRules.isNotEmpty;

  Future<void> initSkip() async {
    if (isClosed) return;
    if (_useUploaderRules && _uploaderRules.isEmpty) {
      _uploaderRules = Pref.blockUploaderRules;
    }
    if (_hasRules) {
      cancelBlockListener();
      final token = _initToken = Object();
      await bufferStream?.first;
      if (isClosed || token != _initToken) return;
      _blockListener = positionStream?.listen(_runtime.onPosition);
      listenPlaying();
    }
  }

  /// 播放、暂停时通知 [onPlayingChanged]
  void listenPlaying() {
    _playingListener ??= player?.stream.playing.listen(
      (_) => onPlayingChanged(),
    );
  }

  void unlistenPlaying() {
    _playingListener?.cancel();
    _playingListener = null;
  }

  void onPlayingChanged() => _runtime.onStatus();

  /// UP 主规则改了
  void onUploaderRulesChanged() {
    _uploaderRules = _useUploaderRules ? Pref.blockUploaderRules : const [];
    if (_blockListener == null) {
      initSkip();
    } else {
      _runtime.onData();
    }
  }

  void handleSBData(List<SegmentItemModel> list) {
    if (isClosed) return;

    if (list.isNotEmpty) {
      try {
        _hidden = Pref.blockHidden.toSet();
        final known = {
          for (final e in _segmentList)
            if (e.uuid.isNotEmpty) e.uuid,
        };
        final added = <SegmentModel>[];
        for (final item in list) {
          final type = SegmentType.tryParse(item.category);
          if (type == null ||
              !blockConfig.enableList.contains(type) ||
              item.segment[1] < item.segment[0] ||
              known.contains(item.uuid)) {
            continue;
          }
          final segmentModel = SegmentModel.fromItemModel(
            item,
            isBlock ? blockConfig : null,
            index: _segmentList.length + added.length,
          );
          if (segmentModel.isFull) {
            videoLabel?.value +=
                '${videoLabel!.value.isNotEmpty ? '/' : ''}${SegmentType.titleOf(item.category)}';
          }
          added.add(segmentModel);
        }
        _segmentList.addAll(added);

        // _segmentProgressList
        final videoDuration = list.first.videoDuration;
        final duration = videoDuration != null && videoDuration > 0
            ? videoDuration
            : timeLength!;
        segmentProgressList.addAll(
          added.map((e) {
            double start = (e.segment.$1 / duration).clamp(0.0, 1.0);
            double end = (e.segment.$2 / duration).clamp(0.0, 1.0);
            return Segment(
              start: start,
              end: end,
              color: blockConfig._getColor(e.segmentType),
            );
          }),
        );

        if (_blockListener != null) {
          _runtime.onData();
        } else if (autoPlay || preInitPlayer) {
          initSkip();
        }
      } catch (e) {
        if (kDebugMode) debugPrint('failed to parse sponsorblock: $e');
      }
    }
  }

  Future<void>? onSeek(Duration duration);

  /// 从片段列表里跳过或跳到一个片段
  Future<void> onSkip(SegmentModel item, {bool isSkip = true}) async {
    if (isSkip && _blockListener != null) {
      _runtime.command(CommandEvent(.skip, item.id, forceSeek: true));
      return;
    }
    try {
      await onSeek(Duration(milliseconds: item.segment.$2));
      _showBlockToast(
        '${isSkip ? '已跳过' : '已跳至'}${item.segmentType.shortTitle}',
      );
    } catch (e) {
      if (kDebugMode) debugPrint('failed to skip: $e');
      _showBlockToast('跳转失败');
    }
  }

  void _showBlockToast(String msg) {
    SmartDialog.showToast(
      msg,
      alignment: isFullScreen ? const Alignment(0, 0.7) : null,
    );
  }

  /// 点过反对票的片段在本机不再处理
  void _setHidden(String uuid, bool hidden) {
    if (uuid.isEmpty) return;
    final list = Pref.blockHidden.toList()..remove(uuid);
    if (hidden) list.add(uuid);
    // 只留最近的，免得一直变大
    if (list.length > 1000) list.removeRange(0, list.length - 1000);
    GStorage.setting.put(SettingBoxKey.blockHidden, list);
    _hidden = list.toSet();
    if (_blockListener != null) _runtime.onData();
  }

  void _showVoteDialog(SegmentModel segment) {
    showDialog(
      context: Get.context!,
      builder: (context) => SimpleDialog(
        clipBehavior: .hardEdge,
        contentPadding: const .symmetric(vertical: 10),
        children: [
          DialogOption(
            child: const Text('赞成票', style: TextStyle(fontSize: 14)),
            onPressed: () {
              Get.back();
              _doVote(segment.uuid, 1);
            },
          ),
          DialogOption(
            child: const Text('反对票', style: TextStyle(fontSize: 14)),
            onPressed: () {
              Get.back();
              _doVote(segment.uuid, 0);
            },
          ),
          DialogOption(
            child: const Text('更改类别', style: TextStyle(fontSize: 14)),
            onPressed: () {
              Get.back();
              _showCategoryDialog(segment);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _doVote(String uuid, int type) async {
    final res = await SponsorBlock.voteOnSponsorTime(uuid: uuid, type: type);
    if (res.isSuccess) _setHidden(uuid, type == 0);
    SmartDialog.showToast(
      !res.isSuccess
          ? '投票失败: $res'
          : type == 0
          ? '投票成功，以后不再处理这个片段'
          : '投票成功',
    );
  }

  void _showCategoryDialog(SegmentModel segment) {
    showDialog(
      context: Get.context!,
      builder: (context) => SimpleDialog(
        clipBehavior: .hardEdge,
        contentPadding: const .symmetric(vertical: 10),
        children: SegmentType.values
            .where((e) => e.toActionType.contains(segment.actionType))
            .map(
              (item) => ListTile(
                dense: true,
                onTap: () {
                  Get.back();
                  SponsorBlock.voteOnSponsorTime(
                    uuid: segment.uuid,
                    category: item,
                  ).then((i) {
                    SmartDialog.showToast(
                      '类别更改${i.isSuccess ? '成功' : '失败: $i'}',
                    );
                  });
                },
                title: Text.rich(
                  TextSpan(
                    children: [
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Container(
                          height: 10,
                          width: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: blockConfig._getColor(item),
                          ),
                        ),
                        style: const TextStyle(fontSize: 14, height: 1),
                      ),
                      TextSpan(
                        text: ' ${item.title}',
                        style: const TextStyle(fontSize: 14, height: 1),
                      ),
                    ],
                  ),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  void showSBDetail() {
    showDialog(
      context: Get.context!,
      builder: (context) => SimpleDialog(
        clipBehavior: .hardEdge,
        contentPadding: const .symmetric(vertical: 10),
        children: _segmentList
            .map(
              (item) => ListTile(
                onTap: () {
                  Get.back();
                  if (isBlock && item.uuid.isNotEmpty) {
                    _showVoteDialog(item);
                  }
                },
                dense: true,
                title: Text.rich(
                  TextSpan(
                    children: [
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Container(
                          height: 10,
                          width: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: blockConfig._getColor(item.segmentType),
                          ),
                        ),
                        style: const TextStyle(fontSize: 14, height: 1),
                      ),
                      TextSpan(
                        text: ' ${SegmentType.titleOf(item.category)}',
                        style: const TextStyle(fontSize: 14, height: 1),
                      ),
                    ],
                  ),
                ),
                contentPadding: const EdgeInsets.only(left: 16, right: 8),
                subtitle: Text(
                  '${DurationUtils.formatDuration(item.segment.$1 / 1000)} 至 ${DurationUtils.formatDuration(item.segment.$2 / 1000)}',
                  style: const TextStyle(fontSize: 13),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _hidden.contains(item.uuid)
                          ? '已隐藏'
                          : item.isFull
                          ? '整个视频'
                          : item.actionType == .mute &&
                                item.skipType != .showOnly
                          ? '静音'
                          : item.skipType.label,
                      style: const TextStyle(fontSize: 13),
                    ),
                    if (item.segment.$2 != 0)
                      SizedBox(
                        width: 36,
                        height: 36,
                        child: IconButton(
                          tooltip: item.skipType == SkipType.showOnly
                              ? '跳至此片段'
                              : '跳过此片段',
                          onPressed: () {
                            Get.back();
                            onSkip(
                              item,
                              isSkip: item.skipType != SkipType.showOnly,
                            );
                          },
                          style: IconButton.styleFrom(
                            padding: EdgeInsets.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: Icon(
                            item.skipType == SkipType.showOnly
                                ? Icons.my_location
                                : MdiIcons.debugStepOver,
                            size: 18,
                            color: ColorScheme.of(
                              context,
                            ).onSurface.withValues(alpha: 0.7),
                          ),
                        ),
                      )
                    else
                      const SizedBox(width: 10),
                  ],
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  void cancelBlockListener() {
    _initToken = null;
    _blockListener?.cancel();
    _blockListener = null;
    unlistenPlaying();
    // 不再监听就没人能恢复倍速和静音了
    _runtime.release();
  }

  void resetBlock() {
    _generation++;
    cancelBlockListener();
    _runtime.reset();
    _clearSkipCards();
    _holdSince = null;
    _introDone = false;
    videoLabel?.value = '';
    _segmentList.clear();
    segmentProgressList.clear();
  }

  /// 从 [pos]（毫秒）开始播时，开头连着的片段直接跳过，返回真正开始的位置
  Duration? getFirstSegment([int pos = 0]) {
    if (_useUploaderRules) _uploaderRules = Pref.blockUploaderRules;
    // 还不知道 UP 主是不是在白名单里，播起来以后再处理
    final onHold =
        _useUploaderRules && _uploaderRules.isNotEmpty && uploaderMid == null;
    if (!onHold && !skipDisabled && !blockConfig.skipOptions.speedUp) {
      final start = pos / 1000;
      final (:time, :ids) = leadingSkip(
        skipSegments,
        policy: blockConfig.skipOptions.policy,
        from: start,
      );
      if (ids.isNotEmpty) {
        pos = (time * 1000).round();
        _onApplied(ids, saved: time - start, silent: _showsUndo);
        _runtime.markApplied(ids);
      }
    }
    if (pos != 0) {
      return Duration(milliseconds: pos);
    }
    return null;
  }

  @override
  void onClose() {
    for (final timer in _cardTimers.values) {
      timer.cancel();
    }
    _cardTimers.clear();
    if (blockConfig.enableBlock) {
      resetBlock();
    }
    super.onClose();
  }
}
