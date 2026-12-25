enum ActionType {
  skip('跳过'),
  mute('静音'),
  full('整个视频'),
  poi('精彩时刻'),
  ;

  final String title;
  const ActionType(this.title);

  /// 番剧自带的片头片尾没有这一项，按跳过处理
  static ActionType tryParse(String? name) => values.asNameMap()[name] ?? skip;
}
