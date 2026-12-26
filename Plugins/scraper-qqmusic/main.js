// TapeAmp Official Scraper Plugin: QQ Music (QQ 音乐)
(function () {
  const HEADERS = {
    "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15",
    "Referer": "https://y.qq.com/"
  };

  function decodeEntities(s) {
    if (!s) return "";
    return String(s)
      .replace(/&#58;/g, ":")
      .replace(/&#46;/g, ".")
      .replace(/&#32;/g, " ")
      .replace(/&#38;/g, "&")
      .replace(/&#39;|&apos;/g, "'")
      .replace(/&quot;/g, "\"")
      .replace(/&amp;/g, "&")
      .replace(/&lt;/g, "<")
      .replace(/&gt;/g, ">");
  }

  function searchQQ(query) {
    const body = JSON.stringify({
      comm: { ct: "19", cv: "1859", uin: "0" },
      req: {
        method: "DoSearchForQQMusicDesktop",
        module: "music.search.SearchCgiService",
        param: { grp: 1, num_per_page: 6, page_num: 1, query: query, search_type: 0 }
      }
    });
    const res = tapeamp.fetch("https://u.y.qq.com/cgi-bin/musicu.fcg", {
      method: "POST",
      headers: Object.assign({ "Content-Type": "application/json" }, HEADERS),
      body: body
    });
    if (!res.ok) return [];
    try {
      const json = JSON.parse(res.body || "{}");
      return (json && json.req && json.req.data && json.req.data.body && json.req.data.body.song && json.req.data.body.song.list) || [];
    } catch (e) {
      return [];
    }
  }

  function fetchQQLyrics(songmid) {
    if (!songmid) return null;
    const url = "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=" + encodeURIComponent(songmid) + "&format=json&nobase64=1";
    const res = tapeamp.fetch(url, { method: "GET", headers: HEADERS });
    if (!res.ok) return null;
    try {
      const j = JSON.parse(res.body || "{}");
      let lrc = decodeEntities(j.lyric || "").trim();
      const trans = decodeEntities(j.trans || "").trim();
      if (!lrc) return null;
      if (trans && trans.indexOf("[0") >= 0) {
        lrc += "\n" + trans;
      }
      return lrc;
    } catch (e) {
      return null;
    }
  }

  globalThis.TapeAmpPlugin = {
    searchMetadata: function (args) {
      const title = String(args.title || "").trim();
      const artist = String(args.artist || "").trim();
      if (!title) return { candidates: [] };

      const queries = [];
      if (artist && artist !== "未知艺术家") queries.push(title + " " + artist);
      queries.push(title);

      let list = [];
      for (let i = 0; i < queries.length; i++) {
        list = searchQQ(queries[i]);
        if (list.length > 0) break;
      }
      if (!list.length) return { candidates: [] };

      const mode = String(args.mode || "all");
      const maxCount = mode === "cover" ? 6 : (mode === "lyrics" ? 5 : 4);
      const maxLyricsFetch = mode === "lyrics" ? 5 : (mode === "all" ? 2 : 0);

      const candidates = list.slice(0, maxCount).map((s, idx) => {
        const name = decodeEntities(s.name || s.title || "");
        const singerList = (s.singer || []).map(x => decodeEntities(x.name || "")).filter(Boolean);
        const singers = singerList.join(" / ");
        const albumArtist = singerList.length > 0 ? singerList[0] : "";
        const alb = s.album || {};
        const albumName = decodeEntities(alb.name || "");
        const albMid = String(alb.mid || "");
        const pub = String(s.time_public || alb.time_public || "");
        const yr = parseInt(pub.slice(0, 4), 10) || 0;
        const trackNo = Number(s.index_album || 0);
        const discNo = Number(s.index_cd || 0) > 0 ? Number(s.index_cd) : 0;
        const durSec = Number(s.interval || 0);
        const coverURL = albMid ? ("https://y.gtimg.cn/music/photo_new/T002R800x800M000" + albMid + ".jpg") : null;
        const synced = idx < maxLyricsFetch ? fetchQQLyrics(String(s.mid || "")) : null;

        return {
          title: name,
          artist: singers,
          album: albumName,
          albumArtist: albumArtist,
          year: (yr >= 1920 && yr <= 2100) ? yr : 0,
          trackNumber: trackNo,
          discNumber: discNo,
          duration: durSec,
          coverURL: coverURL,
          syncedLyrics: synced,
          confidence: idx === 0 ? 0.92 : 0.85
        };
      }).filter(c => c.title.length > 0);

      return { candidates: candidates };
    }
  };
})();
