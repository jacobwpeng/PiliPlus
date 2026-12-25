// 空降助手的多服务器切换和缓存。
//
// 切换规则参考 BiliFlashDrop / BilibiliSponsorBlock 的
// src/config/serverConfig.ts 和 src/requests/serverRouter.ts（GPL-3.0），
// 见 THIRD_PARTY_NOTICES.md。

/// 决定读取时先试哪个服务器。连不上的服务器过一段时间再试，连续失败等得更久。
///
/// 只用于读取：提交和投票只发给主服务器，重试可能重复提交。
class ServerRouter {
  static const backoff = [
    Duration(minutes: 15),
    Duration(hours: 1),
    Duration(hours: 6),
    Duration(hours: 24),
  ];

  final Map<String, ({int failures, DateTime until})> _failed = {};

  static String normalize(String server) =>
      server.trim().replaceAll(RegExp(r'/+$'), '');

  /// 按尝试顺序排列。全部都在等待时，仍按最早恢复的顺序给出，不会没有可用的
  List<String> candidates(Iterable<String> servers, DateTime now) {
    final seen = <String>{};
    final ready = <String>[];
    final waiting = <String>[];
    for (final e in servers) {
      final server = normalize(e);
      if (server.isEmpty || !seen.add(server)) continue;
      final state = _failed[server];
      (state == null || !now.isBefore(state.until) ? ready : waiting).add(
        server,
      );
    }
    waiting.sort((a, b) => _failed[a]!.until.compareTo(_failed[b]!.until));
    return [...ready, ...waiting];
  }

  void onFailed(String server, DateTime now) {
    server = normalize(server);
    final failures = (_failed[server]?.failures ?? 0) + 1;
    final wait =
        backoff[failures > backoff.length ? backoff.length - 1 : failures - 1];
    _failed[server] = (failures: failures, until: now.add(wait));
  }

  void onSuccess(String server) => _failed.remove(normalize(server));

  void reset() => _failed.clear();

  /// 服务器自己出错或连不上才换下一个；404 等是正常答复
  static bool shouldRetry(int? statusCode) =>
      statusCode == null || statusCode < 0 || statusCode >= 500;
}

/// 按最近使用淘汰、会过期的内存缓存，同一个键同时只请求一次
class ExpiringCache<T> {
  ExpiringCache({
    required this.maxAge,
    this.maxSize = 100,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Duration maxAge;
  final int maxSize;
  final DateTime Function() _now;

  final Map<String, ({DateTime time, T value})> _cache = {};
  final Map<String, Future<T?>> _pending = {};

  T? operator [](String key) {
    final entry = _cache.remove(key);
    if (entry == null || _now().difference(entry.time) > maxAge) return null;
    _cache[key] = entry;
    return entry.value;
  }

  /// [fetch] 返回 null 表示失败，不缓存
  Future<T?> get(String key, Future<T?> Function() fetch) {
    if (this[key] case final value?) return Future.value(value);
    return _pending[key] ??= _fetch(key, fetch);
  }

  Future<T?> _fetch(String key, Future<T?> Function() fetch) async {
    try {
      final value = await fetch();
      if (value != null) {
        _cache[key] = (time: _now(), value: value);
        if (_cache.length > maxSize) _cache.remove(_cache.keys.first);
      }
      return value;
    } finally {
      _pending.remove(key);
    }
  }

  void remove(String key) => _cache.remove(key);

  void clear() => _cache.clear();
}
