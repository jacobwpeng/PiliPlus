// 从弹幕里解析空降时间，例如「空降 7:40」「右滑 3 下」。
//
// 移植自 BiliFlashDrop / BilibiliSponsorBlock 的 src/utils/danmakusUtils.ts
// （GPL-3.0），见 THIRD_PARTY_NOTICES.md。

abstract final class DanmakuTime {
  static final _cnNumber = RegExp('[零一二三四五六七八九两壹贰叁肆伍陆柒捌玖十拾百千万]+');

  static final _time = RegExp(
    r'(?:(\d{1,2})\s*(?:(小时|h|H)|(:|：|；|;|\.|-|—))\s*)?'
    r'(?:(\d{1,2})\s*(分钟|分|:|：|；|;|\.|-|—|m|M)\s*)?'
    r'(?:(\d{1,2}|整)\s*(秒|s|S)?)',
  );

  static final _offset = RegExp(
    r'(?:^|(右|右滑|按|右下|右向|右方向|→|⇒|⇢|⇨|⮕|🡆|🠺|🠾|🢒|👉))(\d+)(下|次)?',
    unicode: true,
  );

  /// 弹幕指向的时间，秒；看不出来时返回 null。
  /// [current] 是弹幕出现的时间，「右滑 x 下」等于往后 5x 秒
  static double? parseTarget(String text, double current) {
    text = text.replaceAllMapped(_cnNumber, (m) => parseChineseNumber(m[0]!));
    if (parseTime(text) case final time?) return time.toDouble();
    if (_parseOffset(text) case final offset?) return current + offset;
    return null;
  }

  static int? parseTime(String text) {
    for (final m in _time.allMatches(text)) {
      final hours = m[1];
      final hasHourSuffix = m[2] != null;
      final minutes = m[4];
      final seconds = m[6];
      if (seconds == null ||
          (m[7] == null && minutes == null && hours == null)) {
        continue;
      }
      var h = hours == null ? 0 : int.parse(hours);
      var min = minutes == null ? 0 : int.parse(minutes);
      final s = seconds == '整' ? 0 : int.parse(seconds);
      // 只有一个分隔符时，前面的是分钟而不是小时
      if (hours != null && !hasHourSuffix && minutes == null) {
        min = h;
        h = 0;
      }
      return h * 3600 + min * 60 + s;
    }
    return null;
  }

  static int? _parseOffset(String text) {
    for (final m in _offset.allMatches(text)) {
      if (m[1] != null || m[3] != null) {
        final offset = int.tryParse(m[2]!);
        if (offset != null && offset > 0) return offset * 5;
      }
    }
    return null;
  }

  /// 只处理到「几十几」，更大的单位返回空字符串
  static String parseChineseNumber(String text) {
    const digits = {
      '零': 0, '一': 1, '二': 2, '三': 3, '四': 4, //
      '五': 5, '六': 6, '七': 7, '八': 8, '九': 9,
      '两': 2, '壹': 1, '贰': 2, '叁': 3, '肆': 4,
      '伍': 5, '陆': 6, '柒': 7, '捌': 8, '玖': 9,
    };
    var num = 0;
    for (final chr in text.split('')) {
      if (digits[chr] case final digit?) {
        num += digit;
      } else if (chr == '十' || chr == '拾') {
        num = (num == 0 ? 1 : num) * 10;
      } else {
        return '';
      }
    }
    return num.toString();
  }
}
