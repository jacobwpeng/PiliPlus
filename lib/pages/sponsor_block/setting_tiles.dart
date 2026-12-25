import 'package:PiliPlus/utils/filtering_text.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

const _titleStyle = TextStyle(fontSize: 15);

TextStyle _subtitleStyle(BuildContext context) =>
    TextStyle(fontSize: 13, color: ColorScheme.of(context).outline);

/// 空降助手设置页里的开关
class BlockSwitchTile extends StatefulWidget {
  const BlockSwitchTile({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  /// 直接存到设置里
  static BlockSwitchTile setting({
    required String title,
    String? subtitle,
    required String settingKey,
    required bool value,
    VoidCallback? onChanged,
  }) => BlockSwitchTile(
    title: title,
    subtitle: subtitle,
    value: value,
    onChanged: (value) async {
      await GStorage.setting.put(settingKey, value);
      onChanged?.call();
    },
  );

  @override
  State<BlockSwitchTile> createState() => _BlockSwitchTileState();
}

class _BlockSwitchTileState extends State<BlockSwitchTile> {
  late bool _value = widget.value;

  @override
  void didUpdateWidget(BlockSwitchTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) _value = widget.value;
  }

  void _update() {
    setState(() => _value = !_value);
    widget.onChanged(_value);
  }

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    onTap: _update,
    title: Text(widget.title, style: _titleStyle),
    subtitle: widget.subtitle == null
        ? null
        : Text(widget.subtitle!, style: _subtitleStyle(context)),
    trailing: Transform.scale(
      alignment: Alignment.centerRight,
      scale: 0.8,
      child: Switch(value: _value, onChanged: (_) => _update()),
    ),
  );
}

/// 点开输入一个数字
class BlockNumberTile extends StatefulWidget {
  const BlockNumberTile({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.min,
    required this.max,
    this.unit = '',
    this.zeroLabel,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final double value;
  final double min;
  final double max;
  final String unit;

  /// 值为 0 时显示的文字
  final String? zeroLabel;
  final ValueChanged<double> onChanged;

  @override
  State<BlockNumberTile> createState() => _BlockNumberTileState();
}

class _BlockNumberTileState extends State<BlockNumberTile> {
  late double _value = widget.value;

  static String _format(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toString();

  Future<void> _edit() async {
    final value = await showNumberDialog(
      context,
      title: widget.title,
      initial: _format(_value),
      unit: widget.unit,
      min: widget.min,
      max: widget.max,
    );
    if (value == null || !mounted) return;
    setState(() => _value = value);
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    onTap: _edit,
    title: Text(widget.title, style: _titleStyle),
    subtitle: widget.subtitle == null
        ? null
        : Text(widget.subtitle!, style: _subtitleStyle(context)),
    trailing: Text(
      _value == 0 && widget.zeroLabel != null
          ? widget.zeroLabel!
          : '${_format(_value)}${widget.unit}',
      style: const TextStyle(fontSize: 13),
    ),
  );
}

class BlockNavTile extends StatelessWidget {
  const BlockNavTile({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    onTap: onTap,
    title: Text(title, style: _titleStyle),
    subtitle: subtitle == null
        ? null
        : Text(subtitle!, style: _subtitleStyle(context)),
    trailing: trailing,
  );
}

/// 返回 [min] 到 [max] 之间的数，取消时返回 null
Future<double?> showNumberDialog(
  BuildContext context, {
  required String title,
  required String initial,
  required double min,
  required double max,
  String unit = '',
}) => showTextDialog<double>(
  context,
  title: title,
  initial: initial,
  suffix: unit,
  number: true,
  parse: (text) {
    final value = double.tryParse(text);
    if (value == null || value < min || value > max) {
      SmartDialog.showToast('请输入 $min 到 $max 之间的数');
      return null;
    }
    return value;
  },
);

/// [parse] 返回 null 时不关闭，由它提示哪里不对
Future<T?> showTextDialog<T extends Object>(
  BuildContext context, {
  required String title,
  String initial = '',
  String? hint,
  String? suffix,
  bool number = false,
  required T? Function(String text) parse,
}) {
  var text = initial;
  return showDialog<T>(
    context: context,
    builder: (context) {
      void submit() {
        if (parse(text.trim()) case final value?) Get.back(result: value);
      }

      return AlertDialog(
        title: Text(title, style: _titleStyle),
        content: TextFormField(
          autofocus: true,
          initialValue: initial,
          onChanged: (value) => text = value,
          onFieldSubmitted: (_) => submit(),
          keyboardType: number ? const .numberWithOptions(decimal: true) : null,
          inputFormatters: number ? FilteringText.decimal : null,
          decoration: InputDecoration(hintText: hint, suffixText: suffix),
        ),
        actions: [
          TextButton(
            onPressed: Get.back,
            child: Text(
              '取消',
              style: TextStyle(color: ColorScheme.of(context).outline),
            ),
          ),
          TextButton(onPressed: submit, child: const Text('确定')),
        ],
      );
    },
  );
}
