// 按 UP 主设置的规则：白名单和固定片头。
//
// 固定片头移植自 BiliFlashDrop / BilibiliSponsorBlock 的
// src/config/uploaderSkipRules.ts（GPL-3.0），见 THIRD_PARTY_NOTICES.md。

class UploaderRule {
  UploaderRule({
    required this.mid,
    this.name = '',
    this.whitelisted = false,
    this.introSeconds = 0,
  });

  final int mid;
  String name;

  /// 看这个 UP 主的视频时不跳过任何片段
  bool whitelisted;

  /// 每个视频开头固定跳过多少秒，0 为不跳过
  double introSeconds;

  bool get isEmpty => !whitelisted && introSeconds <= 0;

  Map<String, dynamic> toJson() => {
    'mid': mid,
    'name': name,
    if (whitelisted) 'whitelisted': true,
    if (introSeconds > 0) 'introSeconds': introSeconds,
  };

  /// 导入的设置可能是坏的，看不懂的条目丢掉
  static UploaderRule? tryParse(Object? json) {
    if (json is! Map) return null;
    final mid = switch (json['mid']) {
      final int value => value,
      final String value => int.tryParse(value) ?? 0,
      _ => 0,
    };
    if (mid <= 0) return null;
    final seconds = json['introSeconds'];
    return UploaderRule(
      mid: mid,
      name: json['name'] is String ? json['name'] as String : '',
      whitelisted: json['whitelisted'] == true,
      introSeconds: seconds is num && seconds.isFinite && seconds > 0
          ? seconds.toDouble()
          : 0,
    );
  }

  static List<UploaderRule> parseList(Object? json) {
    if (json is! List) return [];
    final seen = <int>{};
    return [
      for (final e in json)
        if (tryParse(e) case final rule? when seen.add(rule.mid)) rule,
    ];
  }
}
