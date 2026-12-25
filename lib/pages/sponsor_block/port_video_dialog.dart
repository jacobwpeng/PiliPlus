import 'package:PiliPlus/common/widgets/dialog/dialog.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/models_new/sponsor_block/port_video.dart';
import 'package:PiliPlus/pages/sponsor_block/setting_tiles.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

final _youtubeId = RegExp(
  r'(?:youtu\.be/|youtube\.com/(?:watch\?(?:.*&)?v=|shorts/|embed/|live/))([\w-]{11})|^([\w-]{11})$',
);

/// 从链接或 ID 里取出 YouTube 视频 ID
String? parseYoutubeId(String text) {
  final match = _youtubeId.firstMatch(text.trim());
  return match?.group(1) ?? match?.group(2);
}

/// 查看、投票或新建这个视频和 YouTube 原视频的绑定。
///
/// [ytbId]：简介里点到的 YouTube 视频，没有时让用户输入。返回 true 表示已经
/// 处理，不用再打开链接
Future<bool> showPortVideoDialog(
  BuildContext context,
  VideoDetailController ctr, {
  String? ytbId,
}) async {
  final bvid = ctr.bvid;
  final cid = ctr.cid.value;

  SmartDialog.showLoading();
  final res = await SponsorBlock.getPortVideo(bvid: bvid, cid: cid);
  SmartDialog.dismiss();
  if (!context.mounted) return true;

  switch (res) {
    case Success(:final response?):
      return await showDialog<bool>(
            context: context,
            builder: (_) => _PortVideoDialog(
              ctr: ctr,
              bvid: bvid,
              cid: cid,
              portVideo: response,
            ),
          ) ??
          false;
    case Success():
      break;
    default:
      // 查不到有没有绑定时不能新建，可能重复
      res.toast();
      return false;
  }

  if (ytbId == null) {
    ytbId = await showTextDialog<String>(
      context,
      title: '绑定搬运视频',
      hint: 'YouTube 视频链接或 ID',
      parse: (text) {
        final id = parseYoutubeId(text);
        if (id == null) SmartDialog.showToast('看不出是哪个 YouTube 视频');
        return id;
      },
    );
    if (ytbId == null) return true;
  } else {
    final confirmed = await showConfirmDialog(
      context: context,
      title: const Text('空降助手：搬运视频同步'),
      content: Text('是否将该视频绑定到此YouTube视频($ytbId)'),
    );
    if (!confirmed) return false;
  }

  final duration =
      ctr.timeLength ?? ctr.plPlayerController.durationInMilliseconds;
  if (duration <= 0) {
    SmartDialog.showToast('视频还没加载完');
    return true;
  }
  final result = await SponsorBlock.postPortVideo(
    bvid: bvid,
    cid: cid,
    ytbId: ytbId,
    videoDuration: (duration / 1000).round(),
  );
  SmartDialog.showToast(
    '提交搬运视频${result.isSuccess ? '成功' : '失败: $result'}',
  );
  return true;
}

class _PortVideoDialog extends StatelessWidget {
  const _PortVideoDialog({
    required this.ctr,
    required this.bvid,
    required this.cid,
    required this.portVideo,
  });

  final VideoDetailController ctr;
  final String bvid;
  final int cid;
  final PortVideo portVideo;

  Future<void> _vote(int type) async {
    Get.back(result: true);
    final res = await SponsorBlock.votePortVideo(
      bvid: bvid,
      uuid: portVideo.uuid,
      type: type,
    );
    SmartDialog.showToast(res.isSuccess ? '投票成功' : '投票失败: $res');
  }

  Future<void> _sync() async {
    Get.back(result: true);
    final res = await SponsorBlock.updatePortedSegments(
      bvid: bvid,
      cid: cid,
      uuid: portVideo.uuid,
    );
    if (!res.isSuccess) {
      SmartDialog.showToast('同步失败: $res');
      return;
    }
    SmartDialog.showToast('已同步，重新加载片段');
    if (ctr.bvid == bvid && ctr.cid.value == cid) {
      ctr.reloadSponsorBlock();
    }
  }

  @override
  Widget build(BuildContext context) => SimpleDialog(
    clipBehavior: .hardEdge,
    contentPadding: const .symmetric(vertical: 10),
    title: const Text('搬运视频', style: TextStyle(fontSize: 16)),
    children: [
      BlockNavTile(
        title: '已绑定 YouTube 视频 ${portVideo.ytbId}',
        subtitle: '${portVideo.votes} 票${portVideo.locked ? '，已锁定' : ''}，点击打开',
        onTap: () {
          Get.back(result: true);
          PageUtils.handleWebview('https://youtu.be/${portVideo.ytbId}');
        },
      ),
      BlockNavTile(title: '绑定正确', onTap: () => _vote(1)),
      BlockNavTile(title: '绑定有误', onTap: () => _vote(0)),
      BlockNavTile(
        title: '重新同步片段',
        subtitle: '让服务器从 YouTube 重新获取这个视频的片段',
        onTap: _sync,
      ),
    ],
  );
}
