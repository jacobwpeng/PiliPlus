import 'package:PiliPlus/common/widgets/dialog/dialog.dart';
import 'package:PiliPlus/common/widgets/pair.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/common/widgets/video_card/cover_label.dart';
import 'package:PiliPlus/common/widgets/view_sliver_safe_area.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/http/sponsor_block_api.dart';
import 'package:PiliPlus/http/sponsor_block_router.dart';
import 'package:PiliPlus/models/common/sponsor_block/danmaku_skip_mode.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';
import 'package:PiliPlus/models_new/sponsor_block/block_server.dart';
import 'package:PiliPlus/models_new/sponsor_block/user_info.dart';
import 'package:PiliPlus/pages/setting/slide_color_picker.dart';
import 'package:PiliPlus/pages/setting/widgets/popup_item.dart';
import 'package:PiliPlus/pages/sponsor_block/promo_settings_page.dart';
import 'package:PiliPlus/pages/sponsor_block/setting_tiles.dart';
import 'package:PiliPlus/pages/sponsor_block/uploader_rules_page.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/filtering_text.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:material_ui/material_ui.dart';

class SponsorBlockPage extends StatefulWidget {
  const SponsorBlockPage({super.key});

  @override
  State<SponsorBlockPage> createState() => _SponsorBlockPageState();
}

class _SponsorBlockPageState extends State<SponsorBlockPage> {
  final _textController = TextEditingController();
  double _blockLimit = Pref.blockLimit;
  final _blockSettings = Pref.blockSettings;
  final List<Color> _blockColor = Pref.blockColor;
  String _userId = Pref.blockUserID;
  bool _blockToast = Pref.blockToast;
  String _blockServer = Pref.blockServer;
  bool _blockTrack = Pref.blockTrack;
  final _serverStatus = Rxn<bool>();
  final _userInfo = LoadingState<UserInfo>.loading().obs;

  Box setting = GStorage.setting;

  @override
  void initState() {
    super.initState();
    _checkServerStatus();
    _getUserInfo();
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _checkServerStatus() async {
    _serverStatus.value = null;
    _serverStatus.value = (await SponsorBlock.ready()).isSuccess;
  }

  Future<void> _getUserInfo() async {
    _userInfo.value = await SponsorBlock.userInfo(const [
      'viewCount',
      'minutesSaved',
      'segmentCount',
    ], userId: _userId);
  }

  Widget _blockLimitItem(
    ThemeData theme,
    TextStyle titleStyle,
    TextStyle subTitleStyle,
  ) => Builder(
    builder: (context) {
      return ListTile(
        dense: true,
        onTap: () {
          _textController.text = _blockLimit.toString();
          showDialog(
            context: context,
            builder: (_) => AlertDialog(
              title: Text('最短片段时长', style: titleStyle),
              content: TextFormField(
                keyboardType: const .numberWithOptions(decimal: true),
                controller: _textController,
                autofocus: true,
                decoration: const InputDecoration(suffixText: 's'),
                inputFormatters: FilteringText.decimal,
              ),
              actions: [
                TextButton(
                  onPressed: Get.back,
                  child: Text(
                    '取消',
                    style: TextStyle(color: theme.colorScheme.outline),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    try {
                      _blockLimit = double.parse(_textController.text);
                      Get.back();
                      setting.put(SettingBoxKey.blockLimit, _blockLimit);
                      (context as Element).markNeedsBuild();
                    } catch (e) {
                      SmartDialog.showToast(e.toString());
                    }
                  },
                  child: const Text('确定'),
                ),
              ],
            ),
          );
        },
        title: Text('最短片段时长', style: titleStyle),
        subtitle: Text(
          '忽略短于此时长的片段',
          style: subTitleStyle,
        ),
        trailing: Text(
          '${_blockLimit}s',
          style: const TextStyle(fontSize: 13),
        ),
      );
    },
  );

  Widget _aboutItem(TextStyle titleStyle, TextStyle subTitleStyle) => ListTile(
    dense: true,
    title: Text('关于空降助手', style: titleStyle),
    subtitle: Text(SponsorBlockApi.bsbUrl, style: subTitleStyle),
    onTap: () => PageUtils.launchURL(SponsorBlockApi.bsbUrl),
  );

  Widget _userIdItem(
    ThemeData theme,
    TextStyle titleStyle,
    TextStyle subTitleStyle,
  ) => Builder(
    builder: (context) {
      return ListTile(
        dense: true,
        title: Text('用户ID', style: titleStyle),
        subtitle: Text(_userId, style: subTitleStyle),
        onTap: () {
          final key = GlobalKey<FormFieldState<String>>();
          _textController.text = _userId;
          showDialog(
            context: context,
            builder: (_) {
              return AlertDialog(
                title: Text('用户ID', style: titleStyle),
                content: TextFormField(
                  key: key,
                  minLines: 1,
                  maxLines: 4,
                  autofocus: true,
                  controller: _textController,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z\d]+')),
                  ],
                  decoration: const InputDecoration(errorMaxLines: 2),
                  validator: (value) {
                    if ((value?.length ?? -1) < 30) {
                      return '用户ID要求至少为30个字符长度的纯字符串';
                    }
                    return null;
                  },
                ),
                actions: [
                  TextButton(
                    onPressed: () {
                      Get.back();
                      _userId = Digest(
                        List.generate(16, (_) => Utils.random.nextInt(256)),
                      ).toString();
                      setting.put(SettingBoxKey.blockUserID, _userId);
                      (context as Element).markNeedsBuild();
                    },
                    child: const Text('随机'),
                  ),
                  TextButton(
                    onPressed: Get.back,
                    child: Text(
                      '取消',
                      style: TextStyle(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      if (key.currentState?.validate() == true) {
                        Get.back();
                        _userId = _textController.text;
                        setting.put(SettingBoxKey.blockUserID, _userId);
                        (context as Element).markNeedsBuild();
                      }
                    },
                    child: const Text('确定'),
                  ),
                ],
              );
            },
          );
        },
      );
    },
  );

  Widget _blockToastItem(TextStyle titleStyle) => Builder(
    builder: (context) {
      void update() {
        _blockToast = !_blockToast;
        setting.put(SettingBoxKey.blockToast, _blockToast);
        (context as Element).markNeedsBuild();
      }

      return ListTile(
        dense: true,
        onTap: update,
        title: Text(
          '显示跳过Toast',
          style: titleStyle,
        ),
        trailing: Transform.scale(
          alignment: Alignment.centerRight,
          scale: 0.8,
          child: Switch(
            value: _blockToast,
            onChanged: (val) => update(),
          ),
        ),
      );
    },
  );

  Widget _blockTrackItem(
    TextStyle titleStyle,
    TextStyle subTitleStyle,
  ) => Builder(
    builder: (context) {
      void update() {
        _blockTrack = !_blockTrack;
        setting.put(SettingBoxKey.blockTrack, _blockTrack);
        (context as Element).markNeedsBuild();
      }

      return ListTile(
        dense: true,
        onTap: update,
        title: Text(
          '跳过次数统计跟踪',
          style: titleStyle,
        ),
        subtitle: Text(
          // from origin extension
          '此功能追踪您跳过了哪些片段，让用户知道他们提交的片段帮助了多少人。同时点赞会作为依据，确保垃圾信息不会污染数据库。在您每次跳过片段时，我们都会向服务器发送一条消息。希望大家开启此项设置，以便得到更准确的统计数据。:)',
          style: subTitleStyle,
        ),
        trailing: Transform.scale(
          alignment: Alignment.centerRight,
          scale: 0.8,
          child: Switch(
            value: _blockTrack,
            onChanged: (val) => update(),
          ),
        ),
      );
    },
  );

  Widget _blockUserInfo(
    ThemeData theme,
    TextStyle titleStyle,
    TextStyle subTitleStyle,
  ) => Obx(
    () {
      return ListTile(
        dense: true,
        onTap: () {
          _userInfo.value = LoadingState.loading();
          _getUserInfo();
        },
        title: Text(
          '您的信息',
          style: titleStyle,
        ),
        subtitle: switch (_userInfo.value) {
          Loading() => const SizedBox.shrink(),
          Success<UserInfo>(:final response) => Text(
            response.toString(),
            style: subTitleStyle,
          ),
          Error(:final errMsg) => Text(
            errMsg ?? '服务器错误',
            style: subTitleStyle.copyWith(color: theme.colorScheme.error),
          ),
        },
      );
    },
  );

  Widget _blockServerItem(
    ThemeData theme,
    TextStyle titleStyle,
    TextStyle subTitleStyle,
  ) => Builder(
    builder: (context) {
      return ListTile(
        dense: true,
        onTap: () {
          _textController.text = _blockServer;
          showDialog(
            context: context,
            builder: (_) => AlertDialog(
              title: Text('服务器地址', style: titleStyle),
              content: TextFormField(
                keyboardType: TextInputType.url,
                controller: _textController,
                autofocus: true,
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Get.back();
                    _blockServer = SponsorBlockApi.server;
                    setting.delete(SettingBoxKey.blockServer);
                    SponsorBlock.clearCache();
                    _checkServerStatus();
                    _getUserInfo();
                    (context as Element).markNeedsBuild();
                  },
                  child: const Text('重置'),
                ),
                TextButton(
                  onPressed: Get.back,
                  child: Text(
                    '取消',
                    style: TextStyle(color: theme.colorScheme.outline),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    Get.back();
                    _blockServer = _textController.text;
                    setting.put(SettingBoxKey.blockServer, _blockServer);
                    SponsorBlock.clearCache();
                    _checkServerStatus();
                    _getUserInfo();
                    (context as Element).markNeedsBuild();
                  },
                  child: const Text('确定'),
                ),
              ],
            ),
          );
        },
        title: Text(
          '服务器地址',
          style: titleStyle,
        ),
        subtitle: Text(
          _blockServer,
          style: subTitleStyle,
        ),
      );
    },
  );

  Widget _serverStatusItem(ThemeData theme, TextStyle titleStyle) => Obx(
    () {
      String status;
      Color? color;
      switch (_serverStatus.value) {
        case null:
          status = '——';
        case true:
          status = '正常';
          color = theme.colorScheme.primary;
        case false:
          status = '错误';
          color = theme.colorScheme.error;
      }
      return ListTile(
        dense: true,
        onTap: _checkServerStatus,
        title: Text('服务器状态', style: titleStyle),
        trailing: Text(
          status,
          style: TextStyle(fontSize: 13, color: color),
        ),
      );
    },
  );

  void onSelectColor(
    BuildContext context,
    int index,
    Color color,
    Pair<SegmentType, SkipType> item,
  ) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        clipBehavior: Clip.hardEdge,
        contentPadding: const EdgeInsets.symmetric(vertical: 16),
        title: Text.rich(
          TextSpan(
            children: [
              const TextSpan(
                text: 'Color Picker ',
                style: TextStyle(fontSize: 15),
              ),
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Container(
                  height: 10,
                  width: 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color,
                  ),
                ),
                style: const TextStyle(fontSize: 13, height: 1),
              ),
              TextSpan(
                text: ' ${item.first.title}',
                style: const TextStyle(fontSize: 13, height: 1),
              ),
            ],
          ),
        ),
        content: SlideColorPicker(
          color: color,
          showResetBtn: true,
          onChanged: (Color? color) {
            _blockColor[index] = color ?? item.first.color;
            setting.put(
              SettingBoxKey.blockColor,
              _blockColor
                  .map((item) => item.toARGB32().toRadixString(16).substring(2))
                  .toList(),
            );
            (context as Element).markNeedsBuild();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    const titleStyle = TextStyle(fontSize: 15);

    final subTitleStyle = TextStyle(
      fontSize: 13,
      color: theme.colorScheme.outline,
    );

    final divider = Divider(
      height: 1,
      color: theme.colorScheme.outline.withValues(alpha: 0.1),
    );

    final sliverDivider = SliverToBoxAdapter(child: divider);

    final dividerL = SliverToBoxAdapter(
      child: Divider(
        thickness: 16,
        color: theme.colorScheme.outline.withValues(alpha: 0.1),
      ),
    );

    return SimpleScaffold(
      appBar: AppBar(title: const Text('空降助手')),
      body: CustomScrollView(
        slivers: [
          dividerL,
          SliverToBoxAdapter(child: _serverStatusItem(theme, titleStyle)),
          dividerL,
          SliverToBoxAdapter(
            child: _blockLimitItem(theme, titleStyle, subTitleStyle),
          ),
          sliverDivider,
          SliverToBoxAdapter(child: _blockToastItem(titleStyle)),
          sliverDivider,
          SliverToBoxAdapter(child: _blockTrackItem(titleStyle, subTitleStyle)),
          sliverDivider,
          SliverToBoxAdapter(
            child: _blockUserInfo(theme, titleStyle, subTitleStyle),
          ),
          dividerL,
          ..._sections(context, dividerL, divider),
          dividerL,
          SliverList.separated(
            itemCount: _blockSettings.length,
            itemBuilder: (context, index) =>
                _buildItem(theme, index, _blockSettings[index]),
            separatorBuilder: (context, index) => divider,
          ),
          dividerL,
          SliverToBoxAdapter(
            child: _userIdItem(theme, titleStyle, subTitleStyle),
          ),
          sliverDivider,
          SliverToBoxAdapter(
            child: _blockServerItem(theme, titleStyle, subTitleStyle),
          ),
          sliverDivider,
          SliverToBoxAdapter(child: _mirrorsItem()),
          dividerL,
          SliverToBoxAdapter(child: _aboutItem(titleStyle, subTitleStyle)),
          dividerL,
          const ViewSliverSafeArea.bottom(minBottom: 55),
        ],
      ),
    );
  }

  /// 精彩时刻是一个点、AIGC 只标记整个视频，都没有「跳过」可言
  static String _skipLabel(SegmentType type, SkipType skipType) =>
      switch ((type, skipType)) {
        (.poi_highlight, .alwaysSkip) => '自动跳转',
        (.poi_highlight, .skipOnce || .skipManually) => '显示跳转按钮',
        (.aigc, != .disable) => '显示标签',
        _ => skipType.label,
      };

  static bool _canChoose(SegmentType type, SkipType skipType) => switch (type) {
    .poi_highlight => skipType != .skipManually,
    .aigc => skipType == .skipOnce || skipType == .disable,
    _ => true,
  };

  List<Widget> _sections(
    BuildContext context,
    Widget dividerL,
    Widget divider,
  ) {
    void putDouble(String key, double value) => setting.put(key, value);
    Widget section(List<Widget> children) => SliverList.separated(
      itemCount: children.length,
      itemBuilder: (_, index) => children[index],
      separatorBuilder: (_, _) => divider,
    );
    return [
      section([
        BlockSwitchTile.setting(
          title: '用快进代替跳过',
          subtitle: '高倍速放完片段，然后恢复原来的倍速',
          settingKey: SettingBoxKey.blockSpeedUp,
          value: Pref.blockSpeedUp,
        ),
        BlockNumberTile(
          title: '快进倍速',
          subtitle: 'iOS 系统播放器最高 2 倍，已缓存的视频最高 3 倍',
          value: Pref.blockSpeedUpRate,
          min: 1.1,
          max: 16,
          unit: '倍',
          onChanged: (v) => putDouble(SettingBoxKey.blockSpeedUpRate, v),
        ),
        BlockSwitchTile.setting(
          title: '静音片段',
          subtitle: '标注为静音的片段只关掉声音，不跳过画面。关闭后忽略这类片段',
          settingKey: SettingBoxKey.blockMute,
          value: Pref.blockMute,
        ),
        BlockNumberTile(
          title: '跳过前提示',
          subtitle: '提前几秒显示卡片，点一下就不跳过这一次',
          value: Pref.blockPreviewLead,
          min: 0,
          max: 30,
          unit: '秒',
          zeroLabel: '不提示',
          onChanged: (v) => putDouble(SettingBoxKey.blockPreviewLead, v),
        ),
        BlockSwitchTile.setting(
          title: '跳过后显示撤销卡片',
          subtitle: '点一下回到片段开头。开启后代替跳过 Toast',
          settingKey: SettingBoxKey.blockUndoCard,
          value: Pref.blockUndoCard,
        ),
        BlockNumberTile(
          title: '卡片停留时间',
          value: Pref.blockCardDuration,
          min: 1,
          max: 60,
          unit: '秒',
          onChanged: (v) => putDouble(SettingBoxKey.blockCardDuration, v),
        ),
        BlockSwitchTile.setting(
          title: '跳过时播放提示音',
          settingKey: SettingBoxKey.blockSound,
          value: Pref.blockSound,
        ),
      ]),
      dividerL,
      section([
        BlockSwitchTile.setting(
          title: '拖动到片段里时也跳过',
          settingKey: SettingBoxKey.blockSkipOnEntry,
          value: Pref.blockSkipOnEntry,
        ),
        BlockSwitchTile.setting(
          title: '在片段里暂停后改为手动',
          subtitle: '继续播放时不自动跳过这一次',
          settingKey: SettingBoxKey.blockResumeManual,
          value: Pref.blockResumeManual,
        ),
        BlockSwitchTile.setting(
          title: '快进时暂停后改为手动',
          subtitle: '继续播放时不再快进这一次',
          settingKey: SettingBoxKey.blockSpeedResumeManual,
          value: Pref.blockSpeedResumeManual,
        ),
        BlockSwitchTile.setting(
          title: '音乐视频自动跳过所有片段',
          subtitle: '视频里标注了「非音乐部分」时，其他分类也自动跳过',
          settingKey: SettingBoxKey.blockMusicAuto,
          value: Pref.blockMusicAuto,
        ),
        BlockSwitchTile.setting(
          title: '整个视频已标注的分类改为手动',
          subtitle: '例如整个视频标为恰饭时，里面的恰饭片段不自动跳过',
          settingKey: SettingBoxKey.blockFullManual,
          value: Pref.blockFullManual,
        ),
      ]),
      dividerL,
      section([
        BlockNavTile(
          title: 'UP主规则',
          subtitle: '白名单、固定跳过片头',
          onTap: () => Get.to(() => const UploaderRulesPage()),
        ),
        BlockSwitchTile.setting(
          title: '在封面上显示整个视频的标签',
          subtitle: '每组卡片会多一次网络请求',
          settingKey: SettingBoxKey.blockCoverLabel,
          value: Pref.blockCoverLabel,
          onChanged: CoverLabel.reload,
        ),
        PopupListTile<DanmakuSkipMode>(
          dense: true,
          title: const Text('弹幕空降', style: TextStyle(fontSize: 15)),
          // 和旁边的 ListTile 一样粗细
          titleStyle: TextTheme.of(context).bodyLarge,
          value: () => (Pref.blockDmSkip, Pref.blockDmSkip.label),
          itemBuilder: (_) => enumItemBuilder(DanmakuSkipMode.values),
          onSelected: (value, setState) => setting
              .put(SettingBoxKey.blockDmSkip, value.index)
              .whenComplete(setState),
        ),
        BlockNavTile(
          title: '推广识别',
          subtitle: '按关键词标记或隐藏带推广的动态、评论',
          onTap: () => Get.to(() => const PromoSettingsPage()),
        ),
        _statsItem(),
      ]),
    ];
  }

  Widget _statsItem() => Builder(
    builder: (context) => BlockNavTile(
      title: '本机统计',
      subtitle:
          '跳过 ${Pref.blockSkipCount} 个片段，省下 ${DurationUtils.formatDuration(Pref.blockSavedSeconds.round())}。点击清零',
      onTap: () async {
        final confirmed = await showConfirmDialog(
          context: context,
          title: const Text('清零本机统计？'),
        );
        if (!confirmed || !context.mounted) return;
        await setting.deleteAll(const [
          SettingBoxKey.blockSkipCount,
          SettingBoxKey.blockSavedSeconds,
        ]);
        (context as Element).markNeedsBuild();
      },
    ),
  );

  Widget _mirrorsItem() => Builder(
    builder: (context) => BlockNavTile(
      title: '备用服务器',
      subtitle: Pref.blockMirrors.isEmpty
          ? '主服务器连不上时用来读取片段，点击添加'
          : Pref.blockMirrors.join('\n'),
      onTap: () => _editMirrors(context),
    ),
  );

  Future<void> _editMirrors(BuildContext context) async {
    SmartDialog.showLoading();
    final res = await SponsorBlock.getServerList();
    SmartDialog.dismiss();
    if (!context.mounted) return;
    if (!res.isSuccess) SmartDialog.showToast('获取官方服务器清单失败: $res');

    final selected = Pref.blockMirrors.toSet();
    final main = ServerRouter.normalize(_blockServer);
    final official = {
      for (final e in res.dataOrNull ?? const <BlockServer>[])
        if (e.url != main) e.url: e,
    };
    final urls = {...official.keys, ...selected}.toList();
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          contentPadding: const .symmetric(vertical: 12),
          title: const Text('备用服务器', style: TextStyle(fontSize: 16)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: .min,
              children: [
                for (final url in urls)
                  CheckboxListTile(
                    dense: true,
                    value: selected.contains(url),
                    title: Text(url),
                    subtitle: switch (official[url]) {
                      final e? => Text('官方清单 ${e.region} ${e.owner}'.trim()),
                      _ => const Text('自己添加'),
                    },
                    onChanged: (value) => setState(
                      () => value! ? selected.add(url) : selected.remove(url),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                final url = await showTextDialog<String>(
                  context,
                  title: '服务器地址',
                  initial: 'https://',
                  parse: (text) {
                    final uri = Uri.tryParse(text);
                    if (uri == null ||
                        !uri.isScheme('https') ||
                        uri.host.isEmpty) {
                      SmartDialog.showToast('请输入 https 开头的地址');
                      return null;
                    }
                    return ServerRouter.normalize(text);
                  },
                );
                if (url == null || !context.mounted) return;
                setState(() {
                  if (!urls.contains(url)) urls.add(url);
                  selected.add(url);
                });
              },
              child: const Text('手动添加'),
            ),
            TextButton(onPressed: Get.back, child: const Text('完成')),
          ],
        ),
      ),
    );
    await setting.put(
      SettingBoxKey.blockMirrors,
      urls.where(selected.contains).toList(),
    );
    SponsorBlock.clearCache();
    if (context.mounted) (context as Element).markNeedsBuild();
  }

  Widget _buildItem(
    ThemeData theme,
    int index,
    Pair<SegmentType, SkipType> item,
  ) {
    return Builder(
      builder: (context) {
        Color color = _blockColor[index];
        final isDisable = item.second == SkipType.disable;
        return ListTile(
          dense: true,
          enabled: item.second != SkipType.disable,
          onTap: () => onSelectColor(context, index, color, item),
          title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Container(
                        height: 10,
                        width: 10,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: color,
                        ),
                      ),
                      style: const TextStyle(fontSize: 14, height: 1),
                    ),
                    TextSpan(
                      text: ' ${item.first.title}',
                      style: const TextStyle(fontSize: 14, height: 1),
                    ),
                  ],
                ),
              ),
              Builder(
                builder: (btnContext) {
                  return PopupMenuButton<SkipType>(
                    initialValue: item.second,
                    onSelected: (e) {
                      final updateItem = isDisable || e == SkipType.disable;
                      item.second = e;
                      setting.put(
                        SettingBoxKey.blockSettings,
                        _blockSettings.map((e) => e.second.index).toList(),
                      );
                      if (updateItem) {
                        (context as Element).markNeedsBuild();
                      } else {
                        (btnContext as Element).markNeedsBuild();
                      }
                    },
                    itemBuilder: (context) => SkipType.values
                        .where((e) => _canChoose(item.first, e))
                        .map(
                          (e) => PopupMenuItem<SkipType>(
                            value: e,
                            child: Text(_skipLabel(item.first, e)),
                          ),
                        )
                        .toList(),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text.rich(
                        style: TextStyle(
                          height: 1,
                          fontSize: 14,
                          color: isDisable
                              ? theme.colorScheme.outline.withValues(
                                  alpha: 0.7,
                                )
                              : theme.colorScheme.secondary,
                        ),
                        strutStyle: const StrutStyle(
                          height: 1,
                          leading: 0,
                          fontSize: 14,
                        ),
                        TextSpan(
                          children: [
                            TextSpan(text: _skipLabel(item.first, item.second)),
                            WidgetSpan(
                              alignment: .middle,
                              child: Icon(
                                size: 14,
                                MdiIcons.unfoldMoreHorizontal,
                                color: isDisable
                                    ? theme.colorScheme.outline.withValues(
                                        alpha: 0.7,
                                      )
                                    : theme.colorScheme.secondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
          subtitle: Text(
            item.first.description,
            style: TextStyle(
              fontSize: 12,
              color: isDisable ? null : theme.colorScheme.outline,
            ),
          ),
        );
      },
    );
  }
}
