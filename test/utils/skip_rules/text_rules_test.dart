// 弹幕时间的用例移植自 BiliFlashDrop / BilibiliSponsorBlock 的
// test/danmakusUtils.test.ts（GPL-3.0），见 THIRD_PARTY_NOTICES.md。

import 'package:PiliPlus/utils/skip_rules/danmaku_time.dart';
import 'package:PiliPlus/utils/skip_rules/promo_rules.dart';
import 'package:PiliPlus/utils/skip_rules/uploader_rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('解析中文数字', () {
    const cases = {
      '一': '1',
      '两': '2',
      '十': '10',
      '零一': '1',
      '叁拾': '30',
      '十二': '12',
      '二十': '20',
      '二十一': '21',
      '一百': '',
    };
    cases.forEach((text, expected) {
      expect(DanmakuTime.parseChineseNumber(text), expected, reason: text);
    });
  });

  test('从弹幕解析时间', () {
    const cases = {
      '01:23': 83,
      '1:23': 83,
      '1:23:45': 5025,
      '1分23秒': 83,
      '1分23': 83,
      '1分钟整': 60,
      '1小时23分45秒': 5025,
      '友情提醒：11分23秒': 683,
      '11.22': 682,
      '11分钟22秒': 682,
      '8分整': 480,
      '8分01秒': 481,
      '2分15': 135,
      '7分40秒第2段': 460,
      '7分39': 459,
      '7.40': 460,
      '跳楼7：40': 460,
      '友情提醒:15分57秒': 957,
      '15分58秒': 958,
      '6；11': 371,
      '空中力量7.22': 442,
      '跳伞7:20': 440,
      '8.01': 481,
    };
    cases.forEach((text, expected) {
      expect(DanmakuTime.parseTime(text), expected, reason: text);
    });
    expect(DanmakuTime.parseTime('哔哩哔哩 (゜-゜)つロ 干杯~'), isNull);
  });

  test('相对时间按每下 5 秒算', () {
    expect(DanmakuTime.parseTarget('右滑3下', 100), 115);
    expect(DanmakuTime.parseTarget('右三下', 100), 115);
    expect(DanmakuTime.parseTarget('👉6', 100), 130);
    expect(DanmakuTime.parseTarget('七分四十秒', 100), 460);
    // 没有方向也没有单位的数字不算
    expect(DanmakuTime.parseTarget('666', 100), isNull);
    expect(DanmakuTime.parseTarget('哈哈哈', 100), isNull);
  });

  group('推广关键词', () {
    test('内置规则命中常见推广，放过普通内容', () {
      final matcher = PromoMatcher();
      expect(matcher.match('评论区领优惠券，到手价只要 9 块 9'), isNotEmpty);
      expect(matcher.match('淘宝搜索 xxx'), contains('淘宝搜索'));
      expect(matcher.match('今天天气不错，出门散步'), isEmpty);
      expect(matcher.match(''), isEmpty);
    });

    test('可以关掉单条规则，加自己的规则', () {
      const text = '点外卖';
      expect(PromoMatcher().match(text), isNotEmpty);
      expect(PromoMatcher(disabled: {'delivery'}).match(text), isEmpty);
      expect(PromoMatcher(custom: ['天气.?错']).match('天气不错'), {'天气不错'});
    });

    test('写坏的正则忽略，不影响别的规则', () {
      expect(PromoMatcher.isValid('('), isFalse);
      expect(PromoMatcher(custom: ['(', '散步']).match('出门散步'), {'散步'});
    });

    test('按不同关键词的个数算门槛', () {
      final matcher = PromoMatcher(threshold: 2);
      expect(matcher.match('秒杀秒杀秒杀'), isEmpty);
      expect(matcher.match('秒杀，特价'), {'秒杀', '特价'});
    });
  });

  test('UP 主规则丢掉看不懂的条目和重复的', () {
    final rules = UploaderRule.parseList([
      {'mid': 1, 'name': 'a', 'whitelisted': true},
      {'mid': '2', 'introSeconds': 12.5},
      {'mid': 1, 'introSeconds': 3},
      {'mid': 0},
      {'mid': 3, 'introSeconds': -5},
      'x',
      null,
    ]);
    expect(rules.map((e) => e.mid), [1, 2, 3]);
    expect(rules[0].whitelisted, isTrue);
    expect(rules[1].introSeconds, 12.5);
    expect(rules[2].isEmpty, isTrue);
    expect(UploaderRule.parseList('bad'), isEmpty);
    expect(UploaderRule.tryParse(rules[1].toJson())!.introSeconds, 12.5);
  });
}
