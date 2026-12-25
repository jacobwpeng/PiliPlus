/// 搬运视频和 YouTube 原视频的绑定
class PortVideo {
  const PortVideo({
    required this.ytbId,
    required this.uuid,
    this.votes = 0,
    this.locked = false,
  });

  final String ytbId;

  /// 绑定记录的 ID，不是片段的
  final String uuid;
  final int votes;
  final bool locked;

  static PortVideo? tryParse(Object? json) {
    if (json is! Map) return null;
    if (json case {'ytbID': final String ytbId, 'UUID': final String uuid}) {
      return PortVideo(
        ytbId: ytbId,
        uuid: uuid,
        votes: (json['votes'] as num?)?.toInt() ?? 0,
        locked: json['locked'] == 1 || json['locked'] == true,
      );
    }
    return null;
  }
}
