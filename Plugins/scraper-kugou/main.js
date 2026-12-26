// TapeAmp Official Scraper Plugin: KuGou Music (酷狗音乐)
(function () {
  const HEADERS = {
    "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15"
  };

  function stripTags(s) {
    return String(s || "").replace(/<\/?em>/gi, "").trim();
  }

  function searchKuGou(query) {
    const url = "https://songsearch.kugou.com/song_search_v2?keyword=" + encodeURIComponent(query) + "&page=1&pagesize=6&platform=WebFilter";
    const res = tapeamp.fetch(url, { method: "GET", headers: HEADERS });
    if (!res.ok) return [];
    try {
      const j = JSON.parse(res.body || "{}");
      return (j && j.data && j.data.lists) || [];
    } catch (e) {
      return [];
    }
  }

  function fetchKuGouLyrics(keyword, durationSec, fileHash) {
    let url = "https://krcs.kugou.com/search?ver=1&man=yes&client=mobi&keyword=" + encodeURIComponent(keyword);
    if (durationSec > 0) url += "&duration=" + Math.round(durationSec * 1000);
    if (fileHash) url += "&hash=" + encodeURIComponent(fileHash);
    const res = tapeamp.fetch(url, { method: "GET", headers: HEADERS });
    if (!res.ok) return null;
    try {
      const j = JSON.parse(res.body || "{}");
      const cands = j.candidates || [];
      if (!cands.length) return null;
      const best = cands[0];
      const dlUrl = "https://lyrics.kugou.com/download?ver=1&client=pc&id=" + encodeURIComponent(String(best.id)) +
        "&accesskey=" + encodeURIComponent(String(best.accesskey)) + "&fmt=lrc&charset=utf8";
      const dlRes = tapeamp.fetch(dlUrl, { method: "GET", headers: HEADERS });
      if (!dlRes.ok) return null;
      const dlJson = JSON.parse(dlRes.body || "{}");
      if (!dlJson.content) return null;
      const decoded = tapeamp.base64Decode(String(dlJson.content)).trim();
      return decoded || null;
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

      let lists = [];
      for (let i = 0; i < queries.length; i++) {
        lists = searchKuGou(queries[i]);
        if (lists.length > 0) break;
      }
      if (!lists.length) return { candidates: [] };

      const mode = String(args.mode || "all");
      const maxCount = mode === "cover" ? 6 : (mode === "lyrics" ? 5 : 4);
      const maxLyricsFetch = mode === "lyrics" ? 5 : (mode === "all" ? 2 : 0);

      const candidates = lists.slice(0, maxCount).map((item, idx) => {
        const name = stripTags(item.SongName || item.OriSongName || "");
        const singer = stripTags(item.SingerName || "").replace(/、/g, " / ");
        const albumArtist = singer.split(" / ")[0] || "";
        const album = stripTags(item.AlbumName || "");
        const durSec = Number(item.Duration || 0);
        const pub = String(item.PublishDate || "");
        const yr = parseInt(pub.slice(0, 4), 10) || 0;
        let coverURL = null;
        const rawImg = item.Image || item.AlbumImage || "";
        if (rawImg) {
          coverURL = String(rawImg).replace("{size}", "800").replace(/^http:\/\//i, "https://");
        }
        const synced = idx < maxLyricsFetch ? fetchKuGouLyrics((name + " " + singer).trim(), durSec, String(item.FileHash || "")) : null;

        return {
          title: name,
          artist: singer,
          album: album,
          albumArtist: albumArtist,
          year: (yr >= 1920 && yr <= 2100) ? yr : 0,
          duration: durSec,
          coverURL: coverURL,
          syncedLyrics: synced,
          confidence: idx === 0 ? 0.90 : 0.84
        };
      }).filter(c => c.title.length > 0);

      return { candidates: candidates };
    }
  };
})();
