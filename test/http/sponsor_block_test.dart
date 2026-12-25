import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/http/sponsor_block_router.dart';
import 'package:PiliPlus/models/common/sponsor_block/action_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models_new/sponsor_block/block_server.dart';
import 'package:PiliPlus/pages/sponsor_block/port_video_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('只发送视频号哈希的前 4 位', () {
    // 服务器上 skipSegments/7520 的结果里有这个视频
    expect(SponsorBlock.hashPrefix('BV1bY4y1v7Mb'), '7520');
  });

  test('同一组视频里只取这个视频这一 P 的片段', () {
    Map segment(String uuid, Object? cid, [String action = 'skip']) => {
      'cid': cid,
      'category': 'sponsor',
      'actionType': action,
      'segment': [1.5, 20],
      'UUID': uuid,
      'videoDuration': 100,
    }.cast<String, dynamic>();
    final list = SponsorBlock.parseHashSegments(
      [
        {
          'videoID': 'BV1',
          'segments': [
            segment('a', '11'),
            segment('b', '12'),
            segment('c', '', 'mute'),
          ],
        },
        {
          'videoID': 'BV2',
          'segments': [segment('d', '11')],
        },
      ],
      bvid: 'BV1',
      cid: 11,
    );
    expect(list.map((e) => e.uuid), ['a', 'c']);
    expect(list[0].segment, [1500, 20000]);
    expect(ActionType.tryParse(list[1].actionType), ActionType.mute);
    expect(ActionType.tryParse(null), ActionType.skip);
  });

  test('回答的不是列表，或里面有残缺的片段时不出错', () {
    expect(SponsorBlock.decodeList('<html>请先登录</html>'), isNull);
    expect(SponsorBlock.decodeList({'code': -1}), isNull);
    expect(SponsorBlock.decodeList(null), isNull);
    expect(SponsorBlock.decodeList('[1]'), [1]);
    expect(
      SponsorBlock.parseHashSegments(
        [
          1,
          {'videoID': 'BV1'},
          {
            'videoID': 'BV1',
            'segments': [
              null,
              <String, dynamic>{'category': 'sponsor'},
              <String, dynamic>{
                'category': 'sponsor',
                'segment': <num>[1],
              },
            ],
          },
        ],
        bvid: 'BV1',
        cid: 1,
      ),
      isEmpty,
    );
  });

  test('整片标签：AIGC 让位给别的标签，不认识的忽略', () {
    final labels = SponsorBlock.parseVideoLabels([
      {
        'videoID': 'BV1',
        'segments': [
          {'category': 'aigc_script'},
          {'category': 'sponsor'},
          {'category': 'aigc_video'},
        ],
      },
      {
        'videoID': 'BV2',
        'segments': [
          {'category': 'aigc_voiceover'},
        ],
      },
      {
        'videoID': 'BV3',
        'segments': [
          {'category': 'something_new'},
        ],
      },
    ]);
    expect(labels, {'BV1': 'sponsor', 'BV2': 'aigc_voiceover'});
    expect(SegmentType.tryParse('aigc_voiceover'), SegmentType.aigc);
    expect(SegmentType.tryParse('aigc'), isNull);
    expect(SegmentType.titleOf('aigc_voiceover'), 'AIGC配音');
    expect(SegmentType.aigc.apiName(.video), 'aigc_video');
    expect(SegmentType.sponsor.apiName(.video), 'sponsor');
  });

  test('搬运视频按分 P 匹配', () {
    final list = [
      {'bvID': 'BV1', 'cid': '1', 'ytbID': 'x', 'UUID': 'u1', 'votes': 2},
      {'bvID': 'BV1', 'cid': '2', 'ytbID': 'y', 'UUID': 'u2', 'locked': 1},
    ];
    final video = SponsorBlock.parsePortVideo(list, bvid: 'BV1', cid: 2)!;
    expect((video.ytbId, video.uuid, video.locked), ('y', 'u2', true));
    expect(SponsorBlock.parsePortVideo(list, bvid: 'BV1', cid: 3), isNull);
    expect(SponsorBlock.parsePortVideo(list, bvid: 'BV9', cid: 1), isNull);
  });

  test('认出各种 YouTube 链接', () {
    const id = 'dQw4w9WgXcQ';
    for (final text in [
      id,
      'https://youtu.be/$id',
      'https://www.youtube.com/watch?v=$id&t=1s',
      'https://www.youtube.com/watch?list=PL1&v=$id',
      'https://youtube.com/shorts/$id',
    ]) {
      expect(parseYoutubeId(text), id, reason: text);
    }
    expect(parseYoutubeId('https://example.com'), isNull);
  });

  test('官方服务器清单只收 https', () {
    final servers = BlockServer.parseList({
      'servers': [
        {'url': 'https://a.example/', 'role': 'primary', 'region': 'CN'},
        {'url': 'http://b.example', 'role': 'mirror'},
        {'role': 'mirror'},
      ],
    });
    expect(servers.single.url, 'https://a.example');
    expect(servers.single.isPrimary, isTrue);
    expect(BlockServer.parseList('bad'), isEmpty);
  });

  group('多服务器', () {
    final now = DateTime(2026);
    const servers = ['https://a/', 'https://b', 'https://a', ' '];

    test('去重，失败的排到最后，等够时间再试', () {
      final router = ServerRouter();
      expect(router.candidates(servers, now), ['https://a', 'https://b']);
      router.onFailed('https://a', now);
      expect(router.candidates(servers, now), ['https://b', 'https://a']);
      expect(
        router.candidates(servers, now.add(const Duration(minutes: 15))),
        ['https://a', 'https://b'],
      );
    });

    test('连续失败等得更久，成功后清零', () {
      final router = ServerRouter();
      for (var i = 0; i < 9; i++) {
        router.onFailed('https://a', now);
      }
      final later = now.add(const Duration(hours: 23));
      expect(router.candidates(servers, later).first, 'https://b');
      router.onSuccess('https://a/');
      expect(router.candidates(servers, now).first, 'https://a');
    });

    test('只有服务器出错才换', () {
      expect(ServerRouter.shouldRetry(-1), isTrue);
      expect(ServerRouter.shouldRetry(503), isTrue);
      expect(ServerRouter.shouldRetry(404), isFalse);
      expect(ServerRouter.shouldRetry(200), isFalse);
    });
  });

  test('缓存会过期、限量，同时的请求只发一次', () async {
    var now = DateTime(2026);
    var calls = 0;
    final cache = ExpiringCache<int>(
      maxAge: const Duration(minutes: 1),
      maxSize: 2,
      now: () => now,
    );
    Future<int?> fetch() async => ++calls;

    final both = await Future.wait([
      cache.get('a', fetch),
      cache.get('a', fetch),
    ]);
    expect(both, [1, 1]);
    now = now.add(const Duration(minutes: 2));
    expect(await cache.get('a', fetch), 2);
    await cache.get('b', fetch);
    await cache.get('c', fetch);
    expect(cache['a'], isNull);
    expect(cache['c'], 4);
    // 失败不缓存
    expect(await cache.get('d', () async => null), isNull);
    expect(await cache.get('d', fetch), 5);
  });
}
