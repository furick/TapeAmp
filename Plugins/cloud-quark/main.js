// TapeAmp Official Cloud Plugin: Quark Drive (夸克网盘)
(function () {
  const UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) quark-cloud-drive/2.5.20 Chrome/100.0.4896.160 Electron/18.3.5.4 Safari/537.36 Channel/pckk_other_ch";

  function headers(cookie) {
    return {
      "Cookie": cookie.trim(),
      "Referer": "https://pan.quark.cn/",
      "Origin": "https://pan.quark.cn",
      "User-Agent": UA,
      "Content-Type": "application/json"
    };
  }

  globalThis.TapeAmpPlugin = {
    testConnection: function (args) {
      if (!args.credential) return { ok: false, message: "请提供夸克网盘 Cookie" };
      const res = tapeamp.fetch("https://drive-pc.quark.cn/1/clouddrive/file/sort?pr=ucpro&fr=pc&pdir_fid=0&_page=1&_size=10", {
        method: "GET",
        headers: headers(args.credential)
      });
      let json = {};
      try { json = JSON.parse(res.body || "{}"); } catch (e) {}
      if (res.ok && Number(json.status) === 200) {
        return { ok: true, message: "夸克网盘连接成功" };
      }
      return { ok: false, message: json.message || ("认证失败 (HTTP " + res.status + ")") };
    },

    listDirectory: function (args) {
      const rawPath = String(args.path || "/");
      const pdir = (rawPath === "/" || rawPath === "" || rawPath === "0") ? "0" : rawPath.replace(/^\/+/, "");
      const url = "https://drive-pc.quark.cn/1/clouddrive/file/sort?pr=ucpro&fr=pc&pdir_fid=" + encodeURIComponent(pdir) + "&_page=1&_size=200&_sort=file_type:asc,file_name:asc";
      const res = tapeamp.fetch(url, { method: "GET", headers: headers(args.credential || "") });
      let json = {};
      try { json = JSON.parse(res.body || "{}"); } catch (e) {}
      if (!res.ok || Number(json.status) !== 200) {
        return { entries: [], error: json.message || ("HTTP " + res.status) };
      }
      const list = (json.data && json.data.list) || [];
      return {
        entries: list.map(it => ({
          id: String(it.fid),
          name: String(it.file_name),
          path: "/" + String(it.fid),
          isDirectory: Boolean(it.dir),
          size: it.size ? Number(it.size) : null,
          coverURL: it.preview_url || null
        }))
      };
    },

    resolveStreamURL: function (args) {
      const fid = String(args.fileId || "").replace(/^\/+/, "");
      const res = tapeamp.fetch("https://drive-pc.quark.cn/1/clouddrive/file/download?pr=ucpro&fr=pc", {
        method: "POST",
        headers: headers(args.credential || ""),
        body: JSON.stringify({ fids: [fid] })
      });
      let json = {};
      try { json = JSON.parse(res.body || "{}"); } catch (e) {}
      const item = json.data && json.data[0];
      if (!res.ok || !item || !item.download_url) {
        throw new Error("夸克网盘获取播放直链失败: " + (json.message || res.status));
      }
      return {
        url: item.download_url,
        headers: {
          "Cookie": String(args.credential || "").trim(),
          "Referer": "https://pan.quark.cn/",
          "User-Agent": UA
        },
        expiresInSeconds: 600,
        size: item.size ? Number(item.size) : null
      };
    }
  };
})();
