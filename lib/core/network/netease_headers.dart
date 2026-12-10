const neteaseUserAgent =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/17.0 Safari/605.1.15';

// The CDN refuses Dart's default user agent even when Referer is supplied.
const neteaseArtworkHeaders = {
  'Referer': 'https://music.163.com/',
  'User-Agent': neteaseUserAgent,
};
