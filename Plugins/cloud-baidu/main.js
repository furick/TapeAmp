// TapeAmp Official Cloud Plugin: Baidu Netdisk (百度网盘)
(function () {
  function isCookieMode(cred) {
    return cred.indexOf("BDUSS=") >= 0 || cred.indexOf(";") >= 0;
  }

  globalThis.TapeAmpPlugin = {
    testConnection: function (args) {
      const cred = String(args.credential || "").trim();
      if (!cred) return { ok: false, message: "请填入百度网盘 Access Token 或包含 BDUSS 的 Cookie" };
      const list = this.listDirectory({ credential: cred, path: "/" });
      if (list.error) return { ok: false, message: list.error };
      return { ok: true, message: "百度网盘连接成功（发现 " + list.entries.length + " 项）" };
    },

    listDirectory: function (args) {
      const cred = String(args.credential || "").trim();
      const dir = String(args.path || "/") || "/";
      let url = "";
      let hdrs = { "User-Agent": "pan.baidu.com" };

      if (isCookieMode(cred)) {
        url = "https://pan.baidu.com/api/list?dir=" + encodeURIComponent(dir) + "&order=name&limit=200&web=1";
        hdrs["Cookie"] = cred;
        hdrs["Referer"] = "https://pan.baidu.com/disk/main";
      } else {
        url = "https://pan.baidu.com/rest/2.0/xpan/file?method=list&dir=" + encodeURIComponent(dir) + "&order=name&limit=200&access_token=" + encodeURIComponent(cred);
      }

      const res = tapeamp.fetch(url, { method: "GET", headers: hdrs });
      let json = {};
      try { json = JSON.parse(res.body || "{}"); } catch (e) {}
      if (!res.ok || Number(json.errno || 0) !== 0) {
        return { entries: [], error: "百度网盘目录读取失败 (errno=" + (json.errno || res.status) + ")" };
      }
      const list = json.list || [];
      return {
        entries: list.map(it => ({
          id: String(it.fs_id),
          name: String(it.server_filename),
          path: String(it.path),
          isDirectory: Number(it.isdir) === 1,
          size: it.size ? Number(it.size) : null,
          coverURL: null
        }))
      };
    },

    resolveStreamURL: function (args) {
      const cred = String(args.credential || "").trim();
      const fsId = String(args.fileId || "");
      const path = String(args.path || "");

      if (isCookieMode(cred)) {
        // Direct PCS download endpoint via Cookie
        const pcsUrl = "https://d.pcs.baidu.com/rest/2.0/pcs/file?method=download&path=" + encodeURIComponent(path);
        return {
          url: pcsUrl,
          headers: { "Cookie": cred, "User-Agent": "pan.baidu.com" },
          expiresInSeconds: 1800
        };
      }

      const metaUrl = "https://pan.baidu.com/rest/2.0/xpan/multimedia?method=filemetas&dlink=1&fsids=" + encodeURIComponent("[" + fsId + "]") + "&access_token=" + encodeURIComponent(cred);
      const res = tapeamp.fetch(metaUrl, { method: "GET", headers: { "User-Agent": "pan.baidu.com" } });
      let json = {};
      try { json = JSON.parse(res.body || "{}"); } catch (e) {}
      const item = json.list && json.list[0];
      if (!res.ok || !item || !item.dlink) {
        throw new Error("百度网盘获取直链失败 (errno=" + (json.errno || res.status) + ")");
      }
      return {
        url: item.dlink + "&access_token=" + encodeURIComponent(cred),
        headers: { "User-Agent": "pan.baidu.com" },
        expiresInSeconds: 1800,
        size: item.size ? Number(item.size) : null
      };
    }
  };
})();
