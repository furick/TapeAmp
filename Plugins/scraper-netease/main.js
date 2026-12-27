// TapeAmp Official Scraper Plugin: NetEase Cloud Music (网易云音乐)
(function () {
  const HEADERS = {
    "Referer": "https://music.163.com/",
    "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15"
  };

  function upgradeHTTPS(url) {
    if (!url) return null;
    const s = String(url).replace(/^http:\/\//i, "https://");
    return s.indexOf("?") >= 0 ? s : (s + "?param=1000y1000");
  }

  function searchNetEase(query) {
    const url = "https://music.163.com/api/cloudsearch/pc?s=" + encodeURIComponent(query) + "&type=1&limit=12&offset=0";
    const res = tapeamp.fetch(url, { method: "GET", headers: HEADERS });
    if (!res.ok) return [];
    try {
      const j = JSON.parse(res.body || "{}");
      return (j && j.result && j.result.songs) || [];
    } catch (e) {
      return [];
    }
  }

  function fetchNetEaseLyrics(songId) {
    if (!songId) return null;
    const url = "https://music.163.com/api/song/lyric?id=" + encodeURIComponent(String(songId)) + "&lv=1&tv=1";
    const res = tapeamp.fetch(url, { method: "GET", headers: HEADERS });
    if (!res.ok) return null;
    try {
      const j = JSON.parse(res.body || "{}");
      let lrc = (j && j.lrc && j.lrc.lyric) ? String(j.lrc.lyric).trim() : "";
      if (!lrc) return null;
      const trans = (j && j.tlyric && j.tlyric.lyric) ? String(j.tlyric.lyric).trim() : "";
      if (trans) lrc += "\n" + trans;
      return lrc;
    } catch (e) {
      return null;
    }
  }

  globalThis.TapeAmpPlugin = {
    searchMetadata: function (args) {
      const title = String(args.title || "").trim();
      const artist = String(args.artist || "").trim();
      const album = String(args.album || "").trim();
      if (!title) return { candidates: [] };

      const queries = [];
      if (artist && artist !== "未知艺术家") queries.push(title + " " + artist);
      queries.push(title);

      let songs = [];
      for (let i = 0; i < queries.length; i++) {
        songs = searchNetEase(queries[i]);
        if (songs.length > 0) break;
      }

      const normAlb = (album && album !== "未知专辑") ? album.toLowerCase().replace(/\s+/g, "") : "";
      if (normAlb) {
        const hasAlbumHit = songs.some(s => {
          const al = s.al || s.album || {};
          const n = String(al.name || "").toLowerCase().replace(/\s+/g, "");
          return n && (n === normAlb || n.indexOf(normAlb) >= 0 || normAlb.indexOf(n) >= 0);
        });
        if (!hasAlbumHit) {
          const albQuery = (artist && artist !== "未知艺术家") ? (title + " " + artist + " " + album) : (title + " " + album);
          const extra = searchNetEase(albQuery);
          if (extra.length > 0) {
            const seen = {};
            songs.forEach(s => { seen[String(s.id || "")] = true; });
            extra.forEach(s => {
              const k = String(s.id || "");
              if (!seen[k]) {
                seen[k] = true;
                songs.push(s);
              }
            });
          }
        }
      }
      if (!songs.length) return { candidates: [] };

      if (normAlb) {
        songs = songs.slice().sort((a, b) => {
          const an = String((a.al || a.album || {}).name || "").toLowerCase().replace(/\s+/g, "");
          const bn = String((b.al || b.album || {}).name || "").toLowerCase().replace(/\s+/g, "");
          const am = an === normAlb ? 2 : ((an && (an.indexOf(normAlb) >= 0 || normAlb.indexOf(an) >= 0)) ? 1 : 0);
          const bm = bn === normAlb ? 2 : ((bn && (bn.indexOf(normAlb) >= 0 || normAlb.indexOf(bn) >= 0)) ? 1 : 0);
          return bm - am;
        });
      }

      const mode = String(args.mode || "all");
      const maxCount = mode === "cover" ? 8 : (mode === "lyrics" ? 5 : 8);
      const maxLyricsFetch = mode === "lyrics" ? 5 : (mode === "all" ? 2 : 0);

      const candidates = songs.slice(0, maxCount).map((s, idx) => {
        const name = String(s.name || "");
        const artistList = (s.ar || s.artists || []).map(a => a.name).filter(Boolean);
        const artists = artistList.join(" / ");
        const albumArtist = artistList.length > 0 ? artistList[0] : "";
        const al = s.al || s.album || {};
        const albumName = String(al.name || "");
        const durSec = Number(s.dt || s.duration || 0) / 1000.0;
        const pubMs = Number(s.publishTime || al.publishTime || 0);
        let year = 0;
        if (pubMs > 0) {
          const y = new Date(pubMs).getUTCFullYear();
          if (y >= 1920 && y <= 2100) year = y;
        }
        const trackNo = Number(s.no || 0);
        const discNo = parseInt(String(s.cd || "0"), 10) || 0;
        const coverURL = upgradeHTTPS(al.picUrl || null);
        const synced = idx < maxLyricsFetch ? fetchNetEaseLyrics(s.id) : null;

        return {
          title: name,
          artist: artists,
          album: albumName,
          albumArtist: albumArtist,
          year: year,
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
