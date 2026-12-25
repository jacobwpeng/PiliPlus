import 'package:PiliPlus/pages/sponsor_block/port_video_dialog.dart';
import 'package:PiliPlus/pages/sponsor_block/setting_tiles.dart';
import 'package:PiliPlus/pages/sponsor_block/uploader_rules_page.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/utils/skip_rules/uploader_rule.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:collection/collection.dart' show IterableExtension;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 播放器「更多设置」里的空降助手：只针对正在看的视频和 UP 主
Future<void> showBlockVideoPanel(
  BuildContext context,
  VideoDetailController ctr,
) => showDialog<void>(
  context: context,
  builder: (_) => _BlockVideoPanel(ctr: ctr, pageContext: context),
);

class _BlockVideoPanel extends StatefulWidget {
  const _BlockVideoPanel({required this.ctr, required this.pageContext});

  final VideoDetailController ctr;
  final BuildContext pageContext;

  @override
  State<_BlockVideoPanel> createState() => _BlockVideoPanelState();
}

class _BlockVideoPanelState extends State<_BlockVideoPanel> {
  VideoDetailController get ctr => widget.ctr;

  late final double _position =
      ctr.plPlayerController.positionInMilliseconds / 1000;

  late final UploaderRule? _rule = switch (ctr.uploaderMid) {
    final int mid when mid > 0 =>
      Pref.blockUploaderRules.firstWhereOrNull((e) => e.mid == mid) ??
          UploaderRule(mid: mid, name: ctr.uploaderName ?? ''),
    _ => null,
  };

  Future<void> _save() async {
    setState(() {});
    final rule = _rule!;
    if (ctr.uploaderName case final name? when name.isNotEmpty) {
      rule.name = name;
    }
    await saveUploaderRule(rule);
    ctr.onUploaderRulesChanged();
  }

  @override
  Widget build(BuildContext context) => SimpleDialog(
    clipBehavior: .hardEdge,
    contentPadding: const .symmetric(vertical: 10),
    title: Text(
      '空降助手${_rule == null || _rule.name.isEmpty ? '' : ' · ${_rule.name}'}',
      style: const TextStyle(fontSize: 16),
    ),
    children: [
      if (ctr.segmentProgressList.isNotEmpty)
        BlockNavTile(
          title: '片段信息',
          subtitle: '${ctr.segmentProgressList.length} 个，可以跳过、投票或更改类别',
          onTap: () {
            Get.back();
            ctr.showSBDetail();
          },
        ),
      if (ctr.isUgc && _rule != null)
        ...uploaderRuleTiles(
          _rule,
          currentSeconds: _position,
          onChanged: _save,
        ),
      if (ctr.isUgc && !ctr.isFileSource) ...[
        BlockNavTile(
          title: '重新加载片段',
          onTap: () async {
            Get.back();
            await ctr.reloadSponsorBlock();
            SmartDialog.showToast(
              ctr.segmentProgressList.isEmpty
                  ? '这个视频没有片段'
                  : '已加载 ${ctr.segmentProgressList.length} 个片段',
            );
          },
        ),
        BlockNavTile(
          title: '搬运视频',
          subtitle: '绑定 YouTube 原视频，同步上面标注的片段',
          onTap: () {
            Get.back();
            if (widget.pageContext.mounted) {
              showPortVideoDialog(widget.pageContext, ctr);
            }
          },
        ),
      ],
    ],
  );
}
