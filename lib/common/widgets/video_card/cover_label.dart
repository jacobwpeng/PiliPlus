import 'dart:async' show Timer;

import 'package:PiliPlus/common/widgets/badge.dart';
import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/widgets.dart';

/// 封面左上角的空降助手标签：整个视频是恰饭、自我推广等。放在 Stack 里
class CoverLabel extends StatefulWidget {
  const CoverLabel({super.key, required this.bvid});

  final String? bvid;

  static bool enabled = _enabled();

  static bool _enabled() => Pref.enableSponsorBlock && Pref.blockCoverLabel;

  static void reload() => enabled = _enabled();

  @override
  State<CoverLabel> createState() => _CoverLabelState();
}

class _CoverLabelState extends State<CoverLabel> {
  Timer? _timer;
  SegmentType? _type;

  @override
  void initState() {
    super.initState();
    _query();
  }

  @override
  void didUpdateWidget(CoverLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bvid != widget.bvid) {
      _type = null;
      _query();
    }
  }

  void _query() {
    _timer?.cancel();
    final bvid = widget.bvid;
    if (!CoverLabel.enabled || bvid == null || bvid.isEmpty) return;
    // 快速滑过的卡片不查
    _timer = Timer(const Duration(milliseconds: 300), () async {
      final type = await SponsorBlock.getVideoLabel(bvid);
      if (!mounted || bvid != widget.bvid || type == null) return;
      if (Pref.blockSettings[type.index].second == SkipType.disable) return;
      setState(() => _type = type);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _type == null
      ? const SizedBox.shrink()
      : PBadge(
          top: 6,
          left: 6,
          size: .small,
          type: .gray,
          text: _type!.shortTitle,
        );
}
