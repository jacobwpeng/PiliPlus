import 'dart:convert' show jsonDecode, jsonEncode, utf8;

import 'package:PiliPlus/build_config.dart';
import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/sponsor_block_api.dart';
import 'package:PiliPlus/http/sponsor_block_router.dart';
import 'package:PiliPlus/models/common/sponsor_block/post_segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models_new/sponsor_block/block_server.dart';
import 'package:PiliPlus/models_new/sponsor_block/port_video.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:PiliPlus/models_new/sponsor_block/user_info.dart';
import 'package:PiliPlus/utils/accounts/account.dart' show NoAccount;
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;

/// https://github.com/hanydd/BilibiliSponsorBlock/wiki/API
abstract final class SponsorBlock {
  static String get _blockServer => Pref.blockServer;

  static final _options = Options(
    followRedirects: true,
    extra: const {'account': NoAccount()},
    // https://github.com/hanydd/BilibiliSponsorBlock/wiki/API#1-%E5%85%AC%E7%94%A8%E5%8F%82%E6%95%B0
    headers: kDebugMode
        ? null
        : {
            'origin': Constants.appName,
            'x-ext-version': BuildConfig.versionName,
          },
    validateStatus: (status) => true,
  );

  static Error _getErrMsg(Response res) {
    String statusMessage = switch (res.statusCode) {
      200 => '意料之外的响应',
      400 => '参数错误',
      403 => '被自动审核机制拒绝',
      404 => '未找到数据',
      409 => '重复提交',
      429 => '提交太快（触发速率控制）',
      500 => '服务器无法获取信息',
      -1 => res.data['message'].toString(), // DioException
      _ => res.statusMessage ?? res.statusCode.toString(),
    };
    if (res.statusCode != null && res.statusCode != -1) {
      final data = res.data;
      if (res.statusCode == 200 ||
          (data is String && data.isNotEmpty && data.length < 200)) {
        statusMessage = '$statusMessage：$data';
      }
    }
    return Error(statusMessage, code: res.statusCode);
  }

  static String _api(String api, [String? server]) =>
      '${server ?? ServerRouter.normalize(_blockServer)}/api/$api';

  static final router = ServerRouter();

  /// 换服务器前最多等多久
  static const _tryTimeout = Duration(seconds: 6);

  /// 读取。主服务器连不上时依次试备用服务器。
  /// [isList]：正常的回答是列表，不是时也换下一个
  static Future<Response> _get(
    String api, {
    Map<String, dynamic>? queryParameters,
    bool isList = false,
  }) async {
    final mirrors = Pref.blockMirrors;
    if (mirrors.isEmpty) {
      return Request().get(
        _api(api),
        queryParameters: queryParameters,
        options: _options,
      );
    }
    final servers = router.candidates([
      _blockServer,
      ...mirrors,
    ], DateTime.now());
    late Response res;
    for (final server in servers) {
      res = await Request().get(
        _api(api, server),
        queryParameters: queryParameters,
        options: _options.copyWith(receiveTimeout: _tryTimeout),
      );
      if (!ServerRouter.shouldRetry(res.statusCode) &&
          !(isList && res.statusCode == 200 && decodeList(res.data) == null)) {
        router.onSuccess(server);
        return res;
      }
      router.onFailed(server, DateTime.now());
    }
    return res;
  }

  /// 只把视频号 SHA-256 的前 4 位发给服务器，服务器返回这一组里所有视频的数据，
  /// 它不知道看的是哪一个
  static String hashPrefix(String bvid) =>
      sha256.convert(utf8.encode(bvid)).toString().substring(0, 4);

  static final _segmentCache = ExpiringCache<List>(
    maxAge: const Duration(minutes: 5),
    maxSize: 30,
  );

  static final _labelCache = ExpiringCache<Map<String, String>>(
    maxAge: const Duration(minutes: 30),
    maxSize: 500,
  );

  /// 下次重新向服务器查这个视频
  static void invalidate(String bvid) {
    final prefix = hashPrefix(bvid);
    _segmentCache.remove(prefix);
    _labelCache.remove(prefix);
  }

  static void clearCache() {
    _segmentCache.clear();
    _labelCache.clear();
    router.reset();
  }

  /// 不是 JSON 时返回 null，例如公共 Wi-Fi 的登录页也会回答 200
  static Object? _json(Object? data) {
    if (data is! String) return data;
    try {
      return jsonDecode(data);
    } on FormatException {
      return null;
    }
  }

  @visibleForTesting
  static List? decodeList(Object? data) => switch (_json(data)) {
    final List list => list,
    _ => null,
  };

  static Future<Response> _post(
    String api, {
    Object? data,
    Map<String, dynamic>? queryParameters,
  }) => Request().post(
    _api(api),
    data: data,
    queryParameters: queryParameters,
    options: _options,
  );

  static Future<LoadingState<List<SegmentItemModel>>> getSkipSegments({
    required String bvid,
    required int cid,
  }) async {
    final prefix = hashPrefix(bvid);
    Response? res;
    final videos = await _segmentCache.get(prefix, () async {
      res = await _get('${SponsorBlockApi.skipSegments}/$prefix', isList: true);
      if (res!.statusCode == 404) return const [];
      return res!.statusCode == 200 ? decodeList(res!.data) : null;
    });
    if (videos == null) {
      return res == null ? const Error('请求失败') : _getErrMsg(res!);
    }
    return Success(parseHashSegments(videos, bvid: bvid, cid: cid));
  }

  /// 从同一组视频里挑出 [bvid] 这一 P 的片段
  static List<SegmentItemModel> parseHashSegments(
    List videos, {
    required String bvid,
    required int cid,
  }) {
    final cidStr = cid.toString();
    return [
      for (final video in videos)
        if (video
            case {
              'videoID': final String id,
              'segments': final List segments,
            }
            when id == bvid)
          for (final e in segments)
            // 没有 cid 的是旧数据，适用于整个视频
            if (e
                case {
                      'segment': [num _, num _],
                      'category': String _,
                      'UUID': String _,
                    } &&
                    final Map<String, dynamic> item
                when item['cid'] == null ||
                    item['cid'].toString().isEmpty ||
                    item['cid'].toString() == cidStr)
              SegmentItemModel.fromJson(item),
    ];
  }

  /// 整个视频的标签，没有时返回 null
  static Future<SegmentType?> getVideoLabel(String bvid) async {
    final prefix = hashPrefix(bvid);
    final labels = await _labelCache.get(prefix, () async {
      final res = await _get(
        '${SponsorBlockApi.videoLabels}/$prefix',
        isList: true,
      );
      if (res.statusCode == 404) return const {};
      if (res.statusCode != 200) return null;
      final list = decodeList(res.data);
      return list == null ? null : parseVideoLabels(list);
    });
    return switch (labels?[bvid]) {
      final category? => SegmentType.tryParse(category),
      _ => null,
    };
  }

  /// 一个视频可能有几条标签，只留一条；有别的标签时不显示 AIGC
  static Map<String, String> parseVideoLabels(List videos) {
    final res = <String, String>{};
    for (final video in videos) {
      if (video case {
        'videoID': final String bvid,
        'segments': final List segments,
      }) {
        for (final e in segments) {
          if (e
              case {
                'category': final String category,
              }
              when SegmentType.tryParse(category) != null) {
            final old = res[bvid];
            if (old == null || SegmentType.tryParse(old) == .aigc) {
              res[bvid] = category;
            }
          }
        }
      }
    }
    return res;
  }

  static Future<LoadingState<List<BlockServer>>> getServerList() async {
    final res = await Request().get(
      SponsorBlockApi.serverList,
      options: _options,
    );
    if (res.statusCode == 200) {
      final list = BlockServer.parseList(_json(res.data));
      if (list.isNotEmpty) return Success(list);
    }
    return _getErrMsg(res);
  }

  static Future<LoadingState<void>> voteOnSponsorTime({
    required String uuid,
    int? type,
    SegmentType? category,
  }) async {
    assert((type == null) != (category == null));
    final res = await _post(
      SponsorBlockApi.voteOnSponsorTime,
      queryParameters: {
        'UUID': uuid,
        'type': ?type,
        'category': ?category?.apiName(.overall),
        'userID': Pref.blockUserID,
      },
    );
    return res.statusCode == 200 ? const Success(null) : _getErrMsg(res);
  }

  static Future<LoadingState<void>> viewedVideoSponsorTime(String uuid) async {
    final res = await _post(
      SponsorBlockApi.viewedVideoSponsorTime,
      data: {'UUID': uuid},
    );
    return res.statusCode == 200 ? const Success(null) : _getErrMsg(res);
  }

  static Future<LoadingState<void>> ready() async {
    final res = await _get(SponsorBlockApi.ready);
    if (res.statusCode == 200) {
      return const Success(null);
    }
    return _getErrMsg(res);
  }

  static Future<LoadingState<UserInfo>> userInfo(
    List<String> query, {
    String? userId,
  }) async {
    final res = await _get(
      SponsorBlockApi.userInfo,
      queryParameters: {
        'userID': userId ?? Pref.blockUserID,
        'values': jsonEncode(query),
      },
    );
    if (res.statusCode == 200) {
      if (res.data case final Map<String, dynamic> data) {
        return Success(UserInfo.fromJson(data));
      }
    }
    return _getErrMsg(res);
  }

  static Future<LoadingState<List<SegmentItemModel>>> postSkipSegments({
    required String bvid,
    required int cid,
    required double videoDuration,
    required List<PostSegmentModel> segments,
  }) async {
    final res = await _post(
      SponsorBlockApi.skipSegments,
      data: {
        'videoID': bvid,
        'cid': cid.toString(),
        'userID': Pref.blockUserID,
        'userAgent': kDebugMode
            ? Constants.userAgent
            : '${Constants.appName}/${BuildConfig.versionName}',
        'videoDuration': videoDuration,
        'segments': segments
            .map(
              (item) => {
                'segment': [item.segment.first, item.segment.second],
                'category': item.apiCategory,
                'actionType': item.actionType.name,
              },
            )
            .toList(),
      },
    );

    if (res.statusCode == 200) {
      if (res.data case final List list) {
        invalidate(bvid);
        return Success(list.map((i) => SegmentItemModel.fromJson(i)).toList());
      }
    }
    return _getErrMsg(res);
  }

  /// 没有绑定时返回 `Success(null)`
  static Future<LoadingState<PortVideo?>> getPortVideo({
    required String bvid,
    required int cid,
  }) async {
    final res = await _get(
      '${SponsorBlockApi.portVideo}/${hashPrefix(bvid)}',
      isList: true,
    );
    if (res.statusCode == 404) return const Success(null);
    if (res.statusCode == 200) {
      if (decodeList(res.data) case final list?) {
        return Success(parsePortVideo(list, bvid: bvid, cid: cid));
      }
    }
    return _getErrMsg(res);
  }

  static PortVideo? parsePortVideo(
    List list, {
    required String bvid,
    required int cid,
  }) {
    for (final e in list) {
      if (e is Map && e['bvID'] == bvid && e['cid'].toString() == '$cid') {
        return PortVideo.tryParse(e);
      }
    }
    return null;
  }

  /// [type] 1 为赞成，0 为反对
  static Future<LoadingState<void>> votePortVideo({
    required String bvid,
    required String uuid,
    required int type,
  }) async {
    final res = await _post(
      SponsorBlockApi.votePort,
      data: {
        'UUID': uuid,
        'bvID': bvid,
        'userID': Pref.blockUserID,
        'type': type,
      },
    );
    return res.statusCode == 200 ? const Success(null) : _getErrMsg(res);
  }

  /// 让服务器重新从 YouTube 同步片段
  static Future<LoadingState<void>> updatePortedSegments({
    required String bvid,
    required int cid,
    required String uuid,
  }) async {
    final res = await _post(
      SponsorBlockApi.updatePortedSegments,
      data: {'videoID': bvid, 'UUID': uuid, 'cid': cid.toString()},
    );
    if (res.statusCode == 200) {
      invalidate(bvid);
      return const Success(null);
    }
    return _getErrMsg(res);
  }

  static Future<LoadingState<String>> postPortVideo({
    required String bvid,
    required int cid,
    required String ytbId,
    required int videoDuration,
  }) async {
    final res = await _post(
      SponsorBlockApi.portVideo,
      data: {
        'bvID': bvid,
        'cid': cid.toString(),
        'ytbID': ytbId,
        'userID': Pref.blockUserID,
        'biliDuration': videoDuration,
      },
    );

    if (res.statusCode == 200) {
      if (res.data case final Map<String, dynamic> data) {
        if (data['UUID'] case String uuid) {
          return Success(uuid);
        }
      }
    }
    return _getErrMsg(res);
  }
}
