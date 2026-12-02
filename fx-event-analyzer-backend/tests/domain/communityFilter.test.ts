import { describe, expect, it } from 'vitest';
import {
  compactText,
  evaluateFilter,
  FILTER_ACTIONS,
  isDuplicateText,
  normalizeText,
  rejectReasonFor,
  type FilterVocabulary,
} from '../../src/domain/communityFilter.js';

const VOCAB: FilterVocabulary = {
  ngWords: ['ばか', '死ね', 'クソ野郎'],
  urlAllow: ['example.com', 'https://www.boj.or.jp/'],
};

function categories(text: string, vocabulary: FilterVocabulary = VOCAB) {
  return evaluateFilter(text, vocabulary).categories;
}

describe('normalization', () => {
  it('folds full-width / half-width forms and case', () => {
    expect(normalizeText('ＬＩＮＥ　ＩＤ')).toBe('line id');
    expect(normalizeText('ﾗｲﾝ')).toBe('ライン');
    expect(normalizeText('Ｈｔｔｐｓ：／／Ｅｘａｍｐｌｅ．ｃｏｍ')).toBe('https://example.com');
  });

  it('removes zero-width characters and separators for word matching', () => {
    expect(normalizeText('ば​か')).toBe('ばか');
    expect(compactText('ば か')).toBe('ばか');
    expect(compactText('バ・カ')).toBe('ばか');
    expect(compactText('ﾊﾞｶ')).toBe('ばか');
  });
});

describe('filter outcome table', () => {
  it('rejects contacts and URLs, holds NG words and definitive claims (settings, not logic)', () => {
    expect(FILTER_ACTIONS).toEqual({ CONTACT: 'REJECT', URL: 'REJECT', NG_WORD: 'HOLD', ASSERTION: 'HOLD' });
  });

  it('clean text passes with no action', () => {
    for (const text of [
      '米雇用統計の結果次第でドル円は上下に振れやすいと考えています。',
      'USD/JPY は 150.25 付近。0.5% の変動に注意。',
      '2026-12-05 21:30 発表。前回は 0.2% でした。',
      '雇用統計が強ければ円安方向、弱ければ円高方向になる可能性があります。',
    ]) {
      expect(evaluateFilter(text, VOCAB)).toEqual({ categories: [], action: null });
    }
  });
});

describe('external contacts (LINE / Telegram / e-mail / phone)', () => {
  it.each([
    'LINE ID は abc123 です',
    'ＬＩＮＥ交換しましょう',
    'ライン追加してください',
    'らいんID: abc',
    'Telegram で配信しています',
    'テレグラムに来てください',
    '詳しくは t.me/xyz',
    'WhatsApp で連絡ください',
    'Discord サーバーに参加',
    'DM ください',
    'dmお願いします',
    'メールは trader@example.com まで',
    '連絡は @fx_trader_01 へ',
    '電話 03-1234-5678',
    '電話 090-1234-5678',
    '09012345678 に電話',
    '０９０－１２３４－５６７８',
    '+81 90 1234 5678',
  ])('rejects: %s', (text) => {
    const result = evaluateFilter(text, VOCAB);
    expect(result.categories).toContain('CONTACT');
    expect(result.action).toBe('REJECT');
    expect(rejectReasonFor(result.categories)).toBe('FILTER_CONTACT');
  });

  it('does not mistake numbers or the pair names for contacts', () => {
    expect(categories('今年の 5 月 3 日から 12.5 円、150.25 円。')).toEqual([]);
    expect(categories('USDJPY と EURUSD を見ています')).toEqual([]);
  });
});

describe('URLs (allow-list from community_filter_terms)', () => {
  it.each([
    'https://evil.example.org/a',
    'http://foo.bar/x',
    'www.shady-site.com',
    '詳細は shady-site.com にあります',
    'ｈｔｔｐｓ：／／ｓｈａｄｙ．ｎｅｔ',
    'shady.co.jp/path?x=1',
    'ドットコムのサイト shady ドット com',
  ])('rejects: %s', (text) => {
    const result = evaluateFilter(text, VOCAB);
    expect(result.categories).toContain('URL');
    expect(rejectReasonFor(result.categories)).toBe('FILTER_URL');
  });

  it('allows hosts on the allow-list (and their sub-domains), nothing else', () => {
    expect(categories('公式は https://example.com/news を参照')).toEqual([]);
    expect(categories('公式は https://blog.example.com/news を参照')).toEqual([]);
    expect(categories('公式は https://www.boj.or.jp/ を参照')).toEqual([]);
    expect(categories('公式は https://notexample.com/ を参照')).toEqual(['URL']);
    expect(categories('公式は https://example.com.evil.net/ を参照')).toEqual(['URL']);
  });
});

describe('NG words (data) hold the post', () => {
  it('matches across full-width, half-width, katakana, spacing and separators', () => {
    for (const text of [
      'お前はバカだ',
      'ばかばかしい',
      'ﾊﾞｶ',
      'ば か',
      'バ・カ',
      '死ね',
      'ク ソ 野 郎',
      'クソ野郎！',
    ]) {
      const result = evaluateFilter(text, VOCAB);
      expect(result.categories, text).toContain('NG_WORD');
      expect(result.action, text).toBe('HOLD');
    }
  });

  it('no vocabulary, no NG-word hit; an empty term never matches everything', () => {
    expect(categories('ばか', { ngWords: [], urlAllow: [] })).toEqual([]);
    expect(categories('普通の文章', { ngWords: [''], urlAllow: [] })).toEqual([]);
  });
});

describe('definitive claims hold the post', () => {
  it.each([
    '絶対に上がる通貨ペアです',
    '必ず儲かる手法',
    '確実に勝てます',
    '１００％勝てる',
    '間違いなく下落します',
    '元本保証です',
    '誰でも簡単に稼げる',
    '必勝法を教えます',
    'ノーリスクで運用',
  ])('holds: %s', (text) => {
    const result = evaluateFilter(text, VOCAB);
    expect(result.categories).toContain('ASSERTION');
    expect(result.action).toBe('HOLD');
  });

  it('ordinary hedged opinions pass', () => {
    expect(categories('上がる可能性が高いと見ていますが、外れるリスクもあります')).toEqual([]);
  });
});

describe('combination and reasons', () => {
  it('REJECT wins over HOLD', () => {
    const result = evaluateFilter('ばか LINE ID abc', VOCAB);
    expect(result.categories).toEqual(['CONTACT', 'NG_WORD']);
    expect(result.action).toBe('REJECT');
  });

  it('the reject reason never echoes the matched text', () => {
    expect(rejectReasonFor(['NG_WORD'])).toBe('FILTER_REJECTED');
    expect(rejectReasonFor(['NG_WORD', 'URL'])).toBe('FILTER_URL');
  });
});

describe('same text again (連投)', () => {
  it('detects a repeat regardless of spacing, width and kana type', () => {
    const recent = ['ドル円は上がると思います', 'ユーロは横ばい'];
    expect(isDuplicateText('ドル円は 上がると思います', recent)).toBe(true);
    expect(isDuplicateText('ﾕｰﾛは横ばい', recent)).toBe(true);
    expect(isDuplicateText('ポンドは下がる', recent)).toBe(false);
    expect(isDuplicateText('   ', [''])).toBe(false);
  });
});
