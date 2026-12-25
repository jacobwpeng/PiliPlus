// 用关键词规则识别动态和评论里的推广。
//
// 规则和匹配方式移植自 BiliFlashDrop / BilibiliSponsorBlock 的
// ota/sponsorRegex.json 和 src/utils/sponsorRegex.ts（GPL-3.0），
// 见 THIRD_PARTY_NOTICES.md。

class PromoRule {
  const PromoRule(this.id, this.name, this.pattern);
  final String id;
  final String name;
  final String pattern;
}

/// 内置规则，对应插件 2025-10-17 的版本
const builtinPromoRules = [
  PromoRule(
    'shoppingFestival',
    '购物节日',
    r'618|11(?!1).11(?:日)?|双(?:11|十一|12|十二)|女神节|开学季|年货节',
  ),
  PromoRule(
    'adLanguage',
    '恰饭暗示',
    r'恰(?:个|了|到)?饭|金主|(他|它|她)(?:们)?家(?:的)?',
  ),
  PromoRule(
    'coupon',
    '优惠券',
    r'(?:评论区)?(?:领(?:取|张|到)?|抢|送|得|叠)(?:我的)?(?:神|优惠|红包|折扣|福利|无门槛|隐藏|秘密|专属|(?:超)?大(?:额)?|额外)+(?:券|卷|劵|q(?:uan)?)?(?:后|到手|价|使用|下单)?|(?:领|抢|得|送)(?:红包|优惠|券|福利)|(?:优惠|(?:券|卷|劵)后|到手|促销|活动|神)价',
  ),
  PromoRule(
    'shoppingSite',
    '购物网站',
    r'(?:淘宝|tb|京东|jd|狗东|拼多多|pdd|天猫|tmall)搜索',
  ),
  PromoRule(
    'returnPolicy',
    '退换货承诺',
    r'(?:随(便|时)|任意)(?:退|退货|换货)|(?:免费|无偿)(?:换(?:个)?新|替换|更换|试用)(?:商品|物品)?',
  ),
  PromoRule(
    'purchaseLink',
    '购买链接',
    r'(?:点(?:击)?|戳|来|我)评论区(?:置顶)?|(?:立即|蓝链|链接|🔗)(?:购买|下单)',
  ),
  PromoRule(
    'guideScan',
    '引导扫码',
    r'(?:vx|wx|微信|软件)扫码(?:领)?(?:优惠|红包|券)?',
  ),
  PromoRule(
    'sameProduct',
    '同款',
    r'(?:我的)?同款(?:[的]?(?:推荐|好物|商品|入手|购买|拥有|分享|安利)?)',
  ),
  PromoRule(
    'misc',
    '杂项关键词',
    r'满\d+|大促|促销|折扣|特价|秒杀|广告|推广|低至|热卖|抢购|新品|豪礼|赠品|密令',
  ),
  PromoRule(
    'delivery',
    '外卖',
    r'(?:饿了么|美(?:团|団)|百度外卖|蜂鸟|达达|UU跑腿|(?:淘宝)?闪购)|(?:点|订|送|吃)(?:外卖|餐)|外卖(?:节|服务|平台|app)',
  ),
];

class PromoMatcher {
  /// [disabled] 是关掉的内置规则，[custom] 是用户自己加的正则
  PromoMatcher({
    Set<String> disabled = const {},
    Iterable<String> custom = const [],
    this.threshold = 1,
  }) : _patterns = [
         for (final rule in builtinPromoRules)
           if (!disabled.contains(rule.id)) _compile(rule.pattern)!,
         for (final pattern in custom) ?_compile(pattern),
       ];

  final List<RegExp> _patterns;

  /// 至少命中多少个不同的关键词才算推广
  final int threshold;

  /// 命中的关键词，去重；不到 [threshold] 时为空
  Set<String> match(String text) {
    if (text.isEmpty) return const {};
    final hits = <String>{};
    for (final pattern in _patterns) {
      for (final m in pattern.allMatches(text)) {
        final hit = m[0]!;
        // 一个字的命中太容易误判
        if (hit.length >= 2) hits.add(hit);
      }
    }
    return hits.length >= (threshold < 1 ? 1 : threshold) ? hits : const {};
  }

  static RegExp? _compile(String pattern) {
    pattern = pattern.trim();
    if (pattern.isEmpty) return null;
    try {
      return RegExp(pattern, caseSensitive: false);
    } on FormatException {
      return null;
    }
  }

  static bool isValid(String pattern) => _compile(pattern) != null;
}
