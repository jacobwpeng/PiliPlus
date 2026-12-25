import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/common/widgets/view_sliver_safe_area.dart';
import 'package:PiliPlus/pages/sponsor_block/setting_tiles.dart';
import 'package:PiliPlus/utils/promo_filter.dart';
import 'package:PiliPlus/utils/skip_rules/uploader_rule.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:collection/collection.dart' show IterableExtension;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 保存一个 UP 主的规则，什么都没设的会删掉
Future<void> saveUploaderRule(UploaderRule rule) async {
  final rules = Pref.blockUploaderRules..removeWhere((e) => e.mid == rule.mid);
  if (!rule.isEmpty) rules.insert(0, rule);
  await GStorage.setting.put(
    SettingBoxKey.blockUploaderRules,
    rules.map((e) => e.toJson()).toList(),
  );
  PromoFilter.reload();
}

class UploaderRulesPage extends StatefulWidget {
  const UploaderRulesPage({super.key});

  @override
  State<UploaderRulesPage> createState() => _UploaderRulesPageState();
}

class _UploaderRulesPageState extends State<UploaderRulesPage> {
  late List<UploaderRule> _rules = Pref.blockUploaderRules;

  Future<void> _save(UploaderRule rule) async {
    await saveUploaderRule(rule);
    if (mounted) setState(() => _rules = Pref.blockUploaderRules);
  }

  Future<void> _add() async {
    final mid = await showTextDialog<int>(
      context,
      title: '添加 UP 主',
      hint: 'UID',
      parse: (text) {
        final mid = int.tryParse(text);
        if (mid == null || mid <= 0) {
          SmartDialog.showToast('UID 是一串数字，在 UP 主主页能看到');
          return null;
        }
        return mid;
      },
    );
    if (mid == null || !mounted) return;
    _edit(
      _rules.firstWhereOrNull((e) => e.mid == mid) ??
          UploaderRule(mid: mid, whitelisted: true),
    );
  }

  Future<void> _edit(UploaderRule rule) async {
    await showUploaderRuleDialog(context, rule);
    await _save(rule);
  }

  static String _describe(UploaderRule rule) => [
    if (rule.whitelisted) '不跳过任何片段',
    if (rule.introSeconds > 0) '跳过开头 ${rule.introSeconds} 秒',
  ].join('，');

  @override
  Widget build(BuildContext context) => SimpleScaffold(
    appBar: AppBar(
      title: const Text('UP主规则'),
      actions: [
        IconButton(
          tooltip: '添加',
          onPressed: _add,
          icon: const Icon(Icons.add),
        ),
        const SizedBox(width: 6),
      ],
    ),
    body: CustomScrollView(
      slivers: [
        if (_rules.isEmpty)
          const ViewSliverSafeArea.horizontal(
            sliver: SliverToBoxAdapter(
              child: Padding(
                padding: .all(24),
                child: Text(
                  '还没有规则。\n可以在这里添加，或在播放器的「更多设置 → 空降助手」里给正在看的 UP 主添加。',
                  textAlign: .center,
                ),
              ),
            ),
          ),
        SliverList.builder(
          itemCount: _rules.length,
          itemBuilder: (context, index) {
            final rule = _rules[index];
            return BlockNavTile(
              title: rule.name.isEmpty ? 'UID ${rule.mid}' : rule.name,
              subtitle: _describe(rule),
              onTap: () => _edit(rule),
              trailing: IconButton(
                tooltip: '删除',
                icon: const Icon(Icons.clear, size: 20),
                onPressed: () => _save(UploaderRule(mid: rule.mid)),
              ),
            );
          },
        ),
        const ViewSliverSafeArea.bottom(minBottom: 55),
      ],
    ),
  );
}

/// 直接修改 [rule]，关闭后由调用者保存。[currentSeconds] 是正在播放的位置
Future<void> showUploaderRuleDialog(
  BuildContext context,
  UploaderRule rule, {
  double? currentSeconds,
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    contentPadding: const .symmetric(vertical: 12),
    title: Text(
      rule.name.isEmpty ? 'UID ${rule.mid}' : rule.name,
      style: const TextStyle(fontSize: 16),
    ),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: .min,
        children: uploaderRuleTiles(
          rule,
          currentSeconds: currentSeconds,
          onChanged: () {},
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: Get.back, child: const Text('完成')),
    ],
  ),
);

List<Widget> uploaderRuleTiles(
  UploaderRule rule, {
  double? currentSeconds,
  required VoidCallback onChanged,
}) => [
  BlockSwitchTile(
    title: '加入白名单',
    subtitle: '看这位 UP 主的视频时不跳过任何片段，也不识别 TA 的推广动态和评论',
    value: rule.whitelisted,
    onChanged: (value) {
      rule.whitelisted = value;
      onChanged();
    },
  ),
  BlockNumberTile(
    key: ValueKey(rule.introSeconds),
    title: '固定跳过片头',
    subtitle: '从头播放这位 UP 主的视频时，跳过开头这么多秒',
    value: rule.introSeconds,
    min: 0,
    max: 600,
    unit: '秒',
    zeroLabel: '不跳过',
    onChanged: (value) {
      rule.introSeconds = value;
      onChanged();
    },
  ),
  if (currentSeconds != null && currentSeconds > 0 && currentSeconds <= 600)
    BlockNavTile(
      title: '把当前位置设为片头结尾',
      subtitle: '${currentSeconds.toStringAsFixed(1)} 秒',
      onTap: () {
        rule.introSeconds = double.parse(currentSeconds.toStringAsFixed(1));
        onChanged();
      },
    ),
];
