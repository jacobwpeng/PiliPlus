/// 官方服务器清单里的一项
class BlockServer {
  const BlockServer({
    required this.url,
    this.owner = '',
    this.region = '',
    this.isPrimary = false,
  });

  final String url;
  final String owner;
  final String region;

  /// 主服务器能提交和投票，镜像只用来读取
  final bool isPrimary;

  /// 看不懂的条目丢掉；只接受 https
  static List<BlockServer> parseList(Object? json) {
    if (json is! Map || json['servers'] is! List) return const [];
    return [
      for (final e in json['servers'])
        if (e case {'url': final String url} when url.startsWith('https://'))
          BlockServer(
            url: url.replaceAll(RegExp(r'/+$'), ''),
            owner: e['owner']?.toString() ?? '',
            region: e['region']?.toString() ?? '',
            isPrimary: e['role'] == 'primary',
          ),
    ];
  }
}
