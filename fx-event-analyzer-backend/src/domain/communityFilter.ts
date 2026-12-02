/**
 * Content filter for community text (posts, comments, display names). Pure functions; the vocabulary that legal
 * adjusts is DATA: NG words and URL allow-list entries come from community_filter_terms (kinds NG_WORD / URL_ALLOW),
 * the patterns below are the defaults for external contacts, URLs and definitive claims.
 *
 * Outcome per category (FILTER_ACTIONS; a setting, not logic):
 *   CONTACT (LINE / Telegram / e-mail / phone ...)  -> REJECT  (422, details.reason FILTER_CONTACT)
 *   URL (not on the allow-list)                     -> REJECT  (422, FILTER_URL)
 *   NG_WORD (community_filter_terms)                -> HOLD    (202, status held; the author is told "held")
 *   ASSERTION (definitive investment claims)        -> HOLD
 * DUPLICATE (the same text posted again) is decided by the caller from recent texts (isDuplicateText) -> REJECT.
 * Hold is for filter hits only (owner decision K3 / DC-8): there is no "first N posts are held" rule.
 */

export type FilterCategory = 'CONTACT' | 'URL' | 'NG_WORD' | 'ASSERTION';
export type FilterAction = 'REJECT' | 'HOLD';

export const FILTER_ACTIONS: Readonly<Record<FilterCategory, FilterAction>> = {
  CONTACT: 'REJECT',
  URL: 'REJECT',
  NG_WORD: 'HOLD',
  ASSERTION: 'HOLD',
};

export interface FilterVocabulary {
  ngWords: readonly string[];
  /** Host suffixes that may be linked (URL_ALLOW), e.g. "example.com". */
  urlAllow: readonly string[];
}

export interface FilterResult {
  /** Categories that matched, in a stable order. Matched words are never returned (they must not be echoed). */
  categories: FilterCategory[];
  /** The strictest action among the matches; null when nothing matched. */
  action: FilterAction | null;
}

const ZERO_WIDTH = /[\u00AD\u200B-\u200F\u2028\u2029\u202A-\u202E\u2060-\u2064\uFEFF]/g;

/** NFKC (full-width -> half-width ASCII, half-width kana -> full-width), lower case, zero-width characters removed. */
export function normalizeText(text: string): string {
  return text.normalize('NFKC').replace(ZERO_WIDTH, '').toLowerCase();
}

/** Katakana -> hiragana so that "バカ" and "ばか" are the same word. */
function katakanaToHiragana(text: string): string {
  return text.replace(/[ァ-ヶ]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 0x60));
}

/** Aggressive form for word matching: normalized, hiragana, and every space / separator / symbol removed ("ば か"). */
export function compactText(text: string): string {
  return katakanaToHiragana(normalizeText(text)).replace(
    /[\s._\-*・･、。,!?！？~〜'"`|/\\()[\]{}<>「」『』【】]+/g,
    '',
  );
}

// ---- external contact ---------------------------------------------------------------------------------------

const CONTACT_PATTERNS: readonly RegExp[] = [
  // chat apps used to lead people away (LINE / Telegram / WhatsApp / Discord / WeChat / Signal / KakaoTalk)
  /(?:\bline\b|ライン|らいん)\s*(?:id|@|アイディー|交換|追加|友達|ともだち|登録|グループ|オープンチャット|オプチャ)/,
  /line\.me|lin\.ee|line@/,
  /telegram|テレグラム|てれぐらむ|\bt\.me\b/,
  /whatsapp|ワッツアップ|ワッツアプ/,
  /discord|ディスコード|ディスコ(?:ー)?ド/,
  /wechat|ウィーチャット|微信/,
  /kakao ?talk|カカオトーク|\bsignal\b.{0,6}(?:id|交換)/,
  // DM invitations
  /(?:dm|ディーエム|ダイレクトメッセージ)\s*(?:ください|下さい|して|お願い|送って|待って|まで|へ|で)/,
  // e-mail address
  /[a-z0-9._%+-]+@[a-z0-9-]+(?:\.[a-z0-9-]+)+/,
  // an @handle that is not part of a word
  /(?:^|[^a-z0-9_])@[a-z0-9_]{3,}/,
  // Japanese phone numbers (0x-xxxx-xxxx / 0x0-xxxx-xxxx / +81 ...): 10 or 11 digits starting with 0
  /(?<![\d.])0\d{1,4}[-\s]\d{1,4}[-\s]\d{3,4}(?![\d])/,
  /(?<![\d.])0[789]0\d{8}(?![\d])/,
  /\+81[-\s]?\d{1,4}[-\s]?\d{1,4}[-\s]?\d{3,4}/,
];

// ---- URL ---------------------------------------------------------------------------------------------------

const TLDS =
  'com|net|org|jp|co\\.jp|ne\\.jp|or\\.jp|io|me|ly|info|biz|xyz|app|dev|ai|gg|tv|cc|to|link|site|online|shop|top|club|live|store|page|blog|vip|work|fun|space|tech|asia|us|uk|cn|kr|ru';
const URL_SCHEME = /\b(?:https?|ftp):\/\/[^\s]+/g;
const URL_WWW = /\bwww\.[^\s]+/g;
const URL_BARE = new RegExp(`(?<![a-z0-9@._-])((?:[a-z0-9-]+\\.)+(?:${TLDS}))(?![a-z0-9-])(?:[/:?#][^\\s]*)?`, 'g');
const URL_DOT_WORD = /ドット\s*(?:com|net|jp|org|co)/;

function hostOf(candidate: string): string {
  const withoutScheme = candidate.replace(/^[a-z]+:\/\//, '');
  const host = withoutScheme.split(/[/:?#]/)[0] ?? '';
  return host.replace(/^www\./, '');
}

function isAllowedHost(host: string, allow: readonly string[]): boolean {
  return allow.some((entry) => {
    const allowed = normalizeText(entry)
      .replace(/^https?:\/\//, '')
      .replace(/^www\./, '')
      .replace(/\/.*$/, '');
    return allowed !== '' && (host === allowed || host.endsWith(`.${allowed}`));
  });
}

function hasDisallowedUrl(normalized: string, allow: readonly string[]): boolean {
  if (URL_DOT_WORD.test(normalized)) return true;
  for (const pattern of [URL_SCHEME, URL_WWW]) {
    for (const match of normalized.matchAll(pattern)) {
      if (!isAllowedHost(hostOf(match[0]), allow)) return true;
    }
  }
  for (const match of normalized.matchAll(URL_BARE)) {
    if (!isAllowedHost(hostOf(match[1] ?? match[0]), allow)) return true;
  }
  return false;
}

// ---- definitive investment claims ----------------------------------------------------------------------------

const ASSERTION_PATTERNS: readonly RegExp[] = [
  /(?:絶対|必ず|確実|間違いなく|100%|ひゃくぱーせんと|百%|ほぼ確実)(?:に|の|で)?.{0,8}(?:上がる|下がる|上昇|下落|儲か|もうか|勝て|勝つ|稼げ|稼ぐ|利益|当たる|あたる)/,
  /元本保証|損しない|負けない|必勝|ノーリスク|リスクなし|誰でも(?:簡単に)?(?:儲|稼|勝)|簡単に(?:稼|儲)|確実に(?:儲|稼)/,
];

// ---- evaluation ---------------------------------------------------------------------------------------------

export function evaluateFilter(text: string, vocabulary: FilterVocabulary): FilterResult {
  const normalized = normalizeText(text);
  const compact = compactText(text);
  const categories: FilterCategory[] = [];

  if (CONTACT_PATTERNS.some((pattern) => pattern.test(normalized) || pattern.test(compact))) {
    categories.push('CONTACT');
  }
  if (hasDisallowedUrl(normalized, vocabulary.urlAllow)) categories.push('URL');
  if (
    vocabulary.ngWords.some((word) => {
      const needle = compactText(word);
      return needle !== '' && compact.includes(needle);
    })
  ) {
    categories.push('NG_WORD');
  }
  if (ASSERTION_PATTERNS.some((pattern) => pattern.test(compactText(text)) || pattern.test(normalized))) {
    categories.push('ASSERTION');
  }

  const actions = categories.map((category) => FILTER_ACTIONS[category]);
  const action: FilterAction | null = actions.includes('REJECT') ? 'REJECT' : actions.includes('HOLD') ? 'HOLD' : null;
  return { categories, action };
}

/** The 422 reason for the first rejecting category. */
export function rejectReasonFor(categories: readonly FilterCategory[]): string {
  const rejecting = categories.find((category) => FILTER_ACTIONS[category] === 'REJECT');
  return rejecting === undefined ? 'FILTER_REJECTED' : `FILTER_${rejecting}`;
}

/** The 422 reason when ANY hit blocks (edits and display names are never held): the first matched category. */
export function blockingReasonFor(categories: readonly FilterCategory[]): string {
  const first = categories[0];
  return first === undefined ? 'FILTER_REJECTED' : `FILTER_${first}`;
}

/** Same text posted again (after normalization), compared with the author's recent texts. */
export function isDuplicateText(text: string, recentTexts: readonly string[]): boolean {
  const key = compactText(text);
  return key !== '' && recentTexts.some((recent) => compactText(recent) === key);
}
