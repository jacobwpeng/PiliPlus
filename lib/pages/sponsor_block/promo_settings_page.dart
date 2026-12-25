import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/common/widgets/view_sliver_safe_area.dart';
import 'package:PiliPlus/models/common/sponsor_block/promo_mode.dart';
import 'package:PiliPlus/pages/setting/widgets/popup_item.dart';
import 'package:PiliPlus/pages/sponsor_block/setting_tiles.dart';
import 'package:PiliPlus/utils/promo_filter.dart';
import 'package:PiliPlus/utils/skip_rules/promo_rules.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// 动态和评论的推广识别
class PromoSettingsPage extends StatefulWidget {
  const PromoSettingsPage({super.key});

  @override
  State<PromoSettingsPage> createState() => _PromoSettingsPageState();
}

class _PromoSettingsPageState extends State<PromoSettingsPage> {
  final _disabled = Pref.promoDisabledRules.toSet();
  final _custom = Pref.promoCustomRules.toList();

  Future<void> _put(String key, Object value) async {
    await GStorage.setting.put(key, value);
    PromoFilter.reload();
  }

  Widget _mode(String title, String key, PromoMode Function() value) =>
      PopupListTile<PromoMode>(
        dense: true,
        title: Text(title, style: const TextStyle(fontSize: 15)),
        titleStyle: TextTheme.of(context).bodyLarge,
        value: () => (value(), value().label),
        itemBuilder: (_) => enumItemBuilder(PromoMode.values),
        onSelected: (value, setState) =>
            _put(key, value.index).whenComplete(setState),
      );

  Future<void> _editCustom([int? index]) async {
    final pattern = await showTextDialog<String>(
      context,
      title: '自定义规则',
      initial: index == null ? '' : _custom[index],
      hint: '关键词或正则表达式',
      parse: (text) {
        if (!PromoMatcher.isValid(text)) {
          SmartDialog.showToast(text.isEmpty ? '不能为空' : '正则表达式有误');
          return null;
        }
        return text;
      },
    );
    if (pattern == null || !mounted) return;
    setState(() {
      if (index == null) {
        if (!_custom.contains(pattern)) _custom.add(pattern);
      } else {
        _custom[index] = pattern;
      }
    });
    _put(SettingBoxKey.promoCustomRules, _custom);
  }

  @override
  Widget build(BuildContext context) {
    final divider = SliverToBoxAdapter(
      child: Divider(
        thickness: 16,
        color: ColorScheme.of(context).outline.withValues(alpha: 0.1),
      ),
    );
    return SimpleScaffold(
      appBar: AppBar(title: const Text('推广识别')),
      body: CustomScrollView(
        slivers: [
          SliverList.list(
            children: [
              _mode('动态', SettingBoxKey.promoDynMode, () => Pref.promoDynMode),
              _mode(
                '评论',
                SettingBoxKey.promoReplyMode,
                () => Pref.promoReplyMode,
              ),
              BlockNumberTile(
                title: '至少命中几个关键词',
                subtitle: '误判较多时调高',
                value: Pref.promoThreshold.toDouble(),
                min: 1,
                max: 10,
                onChanged: (value) =>
                    _put(SettingBoxKey.promoThreshold, value.round()),
              ),
            ],
          ),
          divider,
          SliverList.list(
            children: [
              for (final rule in builtinPromoRules)
                BlockSwitchTile(
                  title: rule.name,
                  value: !_disabled.contains(rule.id),
                  onChanged: (value) {
                    value ? _disabled.remove(rule.id) : _disabled.add(rule.id);
                    _put(SettingBoxKey.promoDisabledRules, _disabled.toList());
                  },
                ),
            ],
          ),
          divider,
          SliverList.list(
            children: [
              for (final (index, pattern) in _custom.indexed)
                BlockNavTile(
                  title: pattern,
                  onTap: () => _editCustom(index),
                  trailing: IconButton(
                    tooltip: '删除',
                    icon: const Icon(Icons.clear, size: 20),
                    onPressed: () {
                      setState(() => _custom.removeAt(index));
                      _put(SettingBoxKey.promoCustomRules, _custom);
                    },
                  ),
                ),
              BlockNavTile(
                title: '添加自定义规则',
                trailing: const Icon(Icons.add, size: 20),
                onTap: _editCustom,
              ),
            ],
          ),
          const ViewSliverSafeArea.bottom(minBottom: 55),
        ],
      ),
    );
  }
}
