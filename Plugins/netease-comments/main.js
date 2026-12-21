// TapeAmp Official Plugin: NetEase Cloud Music Comments + QR Login + Metadata Scraper
// Runs inside macOS JavaScriptCore with zero idle RAM overhead.
(function () {
  const BASE = "https://music.163.com";
  const PRESET_KEY = "0CoJUm6Qyw8W8jud";
  const IV = "0102030405060708";
  const RSA_PUB_N = BigInt("0x00e0b509f6259df8642dbc35662901477df22677ec152b5ff68ace615bb7b725152b3ab17a876aea8a5aa76d2e417629ec4ee341f56135fccf695280104e0312ecbda92557c93870114af6c9d05c4f7f0c3685b7a46bee255932575cce10b424d813cfe4875d3e82047b97ddef52741d546b8e289dc6935b3ece0462db0a22b8e7");
  const RSA_PUB_E = BigInt("0x010001");
  const CHARSET = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";

  function randomKey16() {
    let s = "";
    for (let i = 0; i < 16; i++) s += CHARSET[Math.floor(Math.random() * CHARSET.length)];
    return s;
  }

  function modPow(base, exp, mod) {
    let res = 1n;
    base = base % mod;
    while (exp > 0n) {
      if (exp & 1n) res = (res * base) % mod;
      exp >>= 1n;
      base = (base * base) % mod;
    }
    return res;
  }

  function rsaEncryptHex(reversedKey) {
    let hex = "";
    for (let i = 0; i < reversedKey.length; i++) {
      hex += reversedKey.charCodeAt(i).toString(16).padStart(2, "0");
    }
    const bi = BigInt("0x" + hex);
    return modPow(bi, RSA_PUB_E, RSA_PUB_N).toString(16).padStart(256, "0");
  }

  function weapiEncode(obj) {
    const text = JSON.stringify(obj);
    const secKey = randomKey16();
    const first = tapeamp.aes128CbcEncrypt(text, PRESET_KEY, IV);
    const params = tapeamp.aes128CbcEncrypt(first, secKey, IV);
    const reversed = secKey.split("").reverse().join("");
    const encSecKey = rsaEncryptHex(reversed);
    return "params=" + encodeURIComponent(params) + "&encSecKey=" + encodeURIComponent(encSecKey);
  }

  function getStoredCookie() {
    return tapeamp.secureGet("cookie") || "";
  }

  function extractCsrf(cookie) {
    const m = cookie.match(/__csrf=([^;]+)/);
    return m ? m[1] : "";
  }

  function mergeSetCookie(existing, setCookieHeader) {
    if (!setCookieHeader) return existing;
    const map = {};
    existing.split(";").forEach(pair => {
      const idx = pair.indexOf("=");
      if (idx > 0) map[pair.slice(0, idx).trim()] = pair.slice(idx + 1).trim();
    });
    const matches = setCookieHeader.match(/(MUSIC_U|__csrf|NMTID)=([^;,\s]+)/g) || [];
    matches.forEach(item => {
      const idx = item.indexOf("=");
      if (idx > 0) map[item.slice(0, idx).trim()] = item.slice(idx + 1).trim();
    });
    return Object.keys(map).map(k => k + "=" + map[k]).join("; ");
  }

  function weapiPost(path, dataObj) {
    const cookie = getStoredCookie();
    const csrf = extractCsrf(cookie);
    const payload = Object.assign({}, dataObj, { csrf_token: csrf });
    const url = BASE + path + (path.indexOf("?") >= 0 ? "&" : "?") + "csrf_token=" + encodeURIComponent(csrf);
    const res = tapeamp.fetch(url, {
      method: "POST",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
        "Referer": "https://music.163.com/",
        "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15",
        "Cookie": cookie || "os=pc; appver=3.0.18"
      },
      body: weapiEncode(payload)
    });
    if (res.headers && res.headers["set-cookie"]) {
      const merged = mergeSetCookie(cookie, res.headers["set-cookie"]);
      if (merged && merged.indexOf("MUSIC_U=") >= 0) {
        tapeamp.secureSet("cookie", merged);
      }
    }
    let parsed = {};
    try { parsed = JSON.parse(res.body || "{}"); } catch (e) {}
    return { status: res.status, ok: res.ok, json: parsed, headers: res.headers || {} };
  }

  function getLoggedInUser() {
    const cached = tapeamp.secureGet("user_profile");
    if (!cached) return null;
    try { return JSON.parse(cached); } catch (e) { return null; }
  }

  function fetchAccountProfile() {
    const resp = weapiPost("/weapi/w/nuser/account/get", {});
    const profile = resp.json && resp.json.profile;
    if (profile && profile.userId) {
      const user = {
        userId: String(profile.userId),
        nickname: String(profile.nickname || "网易云用户"),
        avatarURL: profile.avatarUrl || null
      };
      tapeamp.secureSet("user_profile", JSON.stringify(user));
      return user;
    }
    return null;
  }

  function formatTime(ms) {
    if (!ms) return "";
    const d = new Date(ms);
    const y = d.getFullYear();
    const m = String(d.getMonth() + 1).padStart(2, "0");
    const day = String(d.getDate()).padStart(2, "0");
    return y + "-" + m + "-" + day;
  }

  function mapComment(c) {
    const replied = (c.beReplied && c.beReplied.length > 0) ? c.beReplied[0] : null;
    return {
      id: String(c.commentId || ""),
      authorName: (c.user && c.user.nickname) ? String(c.user.nickname) : "匿名听众",
      authorAvatarURL: (c.user && c.user.avatarUrl) ? String(c.user.avatarUrl) : null,
      content: String(c.content || ""),
      timeDisplay: c.timeStr ? String(c.timeStr) : formatTime(c.time),
      likedCount: Number(c.likedCount || 0),
      isLiked: Boolean(c.liked),
      repliedAuthor: replied && replied.user ? String(replied.user.nickname || "") : null,
      repliedContent: replied && replied.content ? String(replied.content || "") : null
    };
  }

  function upgradeHTTPS(url) {
    if (!url) return null;
    const s = String(url).replace(/^http:\/\//i, "https://");
    return s.indexOf("?") >= 0 ? s : (s + "?param=1000y1000");
  }

  function searchSongs(title, artist, duration) {
    const kw = (title + " " + (artist === "未知艺术家" ? "" : artist)).trim();
    if (!kw) return [];
    let songs = [];
    const pcUrl = BASE + "/api/cloudsearch/pc?s=" + encodeURIComponent(kw) + "&type=1&limit=8&offset=0";
    const pcRes = tapeamp.fetch(pcUrl, {
      method: "GET",
      headers: {
        "Referer": "https://music.163.com/",
        "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15"
      }
    });
    try {
      const pcJson = JSON.parse(pcRes.body || "{}");
      songs = (pcJson && pcJson.result && pcJson.result.songs) || [];
    } catch (e) {}

    if (!songs.length) {
      const resp = weapiPost("/weapi/cloudsearch/get/web", {
        s: kw,
        type: 1,
        limit: 8,
        offset: 0
      });
      songs = (resp.json && resp.json.result && resp.json.result.songs) || [];
    }

    return songs.map(s => {
      const artists = (s.ar || s.artists || []).map(a => a.name).join(" / ");
      const album = (s.al && s.al.name) || (s.album && s.album.name) || "";
      const durSec = Number(s.dt || s.duration || 0) / 1000.0;
      const cover = upgradeHTTPS((s.al && s.al.picUrl) || null);
      const pubMs = Number(s.publishTime || (s.album && s.album.publishTime) || 0);
      const year = pubMs > 0 ? new Date(pubMs).getUTCFullYear() : 0;
      const trackNo = Number(s.no || 0);
      let score = 0.5;
      if ((s.name || "").toLowerCase() === (title || "").toLowerCase()) score += 0.25;
      if (artist && artists.toLowerCase().indexOf(artist.toLowerCase()) >= 0) score += 0.15;
      if (duration > 5 && durSec > 5 && Math.abs(duration - durSec) <= 4) score += 0.08;
      return {
        id: String(s.id),
        title: String(s.name || ""),
        artist: artists,
        album: album,
        year: year,
        trackNumber: trackNo,
        durationSeconds: durSec,
        coverURL: cover,
        confidence: Math.min(0.99, score)
      };
    }).sort((a, b) => b.confidence - a.confidence);
  }

  globalThis.TapeAmpPlugin = {
    fetchComments: function (args) {
      const trackId = args.trackId || "";
      const title = args.title || "";
      const artist = args.artist || "";
      const duration = Number(args.duration || 0);
      const page = Math.max(1, Number(args.page || 1));
      const user = getLoggedInUser();

      // Save explicit manual song binding if provided
      if (args.overrideSongId && trackId) {
        tapeamp.cacheSet("bind:" + trackId, String(args.overrideSongId), 0);
      }

      const boundId = args.overrideSongId || (trackId ? tapeamp.cacheGet("bind:" + trackId) : "");
      let candidates = [];
      let songId = boundId;
      let matchedTitle = title;
      let matchedArtist = artist;

      const candCacheKey = "cands:" + title + "|" + artist;
      const cachedCands = tapeamp.cacheGet(candCacheKey);
      if (cachedCands) {
        try { candidates = JSON.parse(cachedCands); } catch (e) {}
      }
      if (!candidates.length) {
        candidates = searchSongs(title, artist, duration);
        if (candidates.length) {
          tapeamp.cacheSet(candCacheKey, JSON.stringify(candidates), 86400);
        }
      }

      if (!songId && candidates.length > 0) {
        songId = candidates[0].id;
      }
      const matchedObj = candidates.find(c => c.id === songId);
      if (matchedObj) {
        matchedTitle = matchedObj.title;
        matchedArtist = matchedObj.artist;
      }

      if (!songId) {
        return {
          matchedSongId: null,
          matchedSongTitle: null,
          matchedSongArtist: null,
          totalCount: 0,
          hotComments: [],
          latestComments: [],
          candidates: candidates.slice(0, 5),
          loggedInUser: user,
          notice: "未在网易云匹配到该曲目，可检查标签或稍后重试"
        };
      }

      // Check comment cache when not logged in and page == 1
      const cmtKey = "cmt:" + songId + ":p" + page + (user ? ":u" : "");
      if (!args.overrideSongId) {
        const hit = tapeamp.cacheGet(cmtKey);
        if (hit) {
          try {
            const parsed = JSON.parse(hit);
            parsed.loggedInUser = user;
            parsed.candidates = candidates.slice(0, 5);
            return parsed;
          } catch (e) {}
        }
      }

      const resp = weapiPost("/weapi/v1/resource/comments/R_SO_4_" + songId, {
        rid: "R_SO_4_" + songId,
        limit: 20,
        offset: (page - 1) * 20,
        beforeTime: 0
      });

      const hot = (resp.json && resp.json.hotComments || []).map(mapComment);
      const latest = (resp.json && resp.json.comments || []).map(mapComment);
      const total = Number((resp.json && resp.json.total) || 0);

      const output = {
        matchedSongId: songId,
        matchedSongTitle: matchedTitle,
        matchedSongArtist: matchedArtist,
        totalCount: total,
        hotComments: hot,
        latestComments: latest,
        candidates: candidates.slice(0, 5),
        loggedInUser: user,
        notice: (hot.length === 0 && latest.length === 0) ? "暂无评论或网络受限" : null
      };

      if (hot.length > 0 || latest.length > 0) {
        tapeamp.cacheSet(cmtKey, JSON.stringify(output), 1800);
      }
      return output;
    },

    startQRLogin: function () {
      const resp = weapiPost("/weapi/login/qrcode/unikey", { type: 1 });
      const unikey = resp.json && resp.json.unikey;
      if (!unikey) {
        throw new Error("获取网易云登录二维码失败，请检查网络连接");
      }
      return {
        unikey: String(unikey),
        qrURL: "https://music.163.com/login?codekey=" + encodeURIComponent(unikey)
      };
    },

    pollQRLogin: function (args) {
      const unikey = args.unikey || "";
      const resp = weapiPost("/weapi/login/qrcode/client/login", {
        type: 1,
        key: unikey
      });
      const code = Number((resp.json && resp.json.code) || 800);
      const msg = String((resp.json && resp.json.message) || "");
      let user = null;
      if (code === 803) {
        user = fetchAccountProfile() || { userId: "me", nickname: "网易云音乐用户", avatarURL: null };
      }
      return {
        code: code,
        message: msg || (code === 801 ? "请使用网易云音乐 App 扫码" : code === 802 ? "已扫码，请在手机确认登录" : code === 803 ? "登录成功" : "二维码已过期"),
        user: user
      };
    },

    logout: function () {
      tapeamp.secureSet("cookie", "");
      tapeamp.secureSet("user_profile", "");
      return { ok: true };
    },

    toggleLike: function (args) {
      if (!getStoredCookie() || getStoredCookie().indexOf("MUSIC_U=") < 0) {
        throw new Error("请先扫码登录网易云账号后再点赞");
      }
      const action = args.like ? "like" : "unlike";
      const resp = weapiPost("/weapi/v1/comment/" + action, {
        threadId: "R_SO_4_" + String(args.songId),
        commentId: String(args.commentId)
      });
      return { ok: Number(resp.json && resp.json.code) === 200 };
    },

    postComment: function (args) {
      if (!getStoredCookie() || getStoredCookie().indexOf("MUSIC_U=") < 0) {
        throw new Error("请先扫码登录网易云账号后再发表评论");
      }
      const isReply = Boolean(args.replyToCommentId);
      const endpoint = isReply ? "/weapi/v1/resource/comments/reply" : "/weapi/v1/resource/comments/add";
      const body = {
        threadId: "R_SO_4_" + String(args.songId),
        content: String(args.content || "")
      };
      if (isReply) body.commentId = String(args.replyToCommentId);
      const resp = weapiPost(endpoint, body);
      return { ok: Number(resp.json && resp.json.code) === 200 };
    },

    // MetadataProvider hook: plugs directly into BatchTagEngine!
    searchMetadata: function (args) {
      const songs = searchSongs(args.title || "", args.artist || "", Number(args.duration || 0)).slice(0, 3);
      const results = songs.map(s => {
        let synced = null;
        const lrcUrl = BASE + "/api/song/lyric?id=" + encodeURIComponent(s.id) + "&lv=1&tv=1";
        const lrcRes = tapeamp.fetch(lrcUrl, {
          method: "GET",
          headers: { "Referer": "https://music.163.com/", "User-Agent": "Mozilla/5.0" }
        });
        let lrcJson = {};
        try { lrcJson = JSON.parse(lrcRes.body || "{}"); } catch (e) {}
        if (lrcJson && lrcJson.lrc && lrcJson.lrc.lyric) {
          synced = lrcJson.lrc.lyric;
          if (lrcJson.tlyric && lrcJson.tlyric.lyric) {
            synced += "\n" + lrcJson.tlyric.lyric;
          }
        }
        return {
          title: s.title,
          artist: s.artist,
          album: s.album,
          year: s.year || 0,
          trackNumber: s.trackNumber || 0,
          duration: s.durationSeconds,
          coverURL: s.coverURL,
          syncedLyrics: synced,
          confidence: s.confidence
        };
      });
      return { candidates: results };
    }
  };
})();
