// TapeAmp Official Cloud Plugin: Aliyun Drive (阿里云盘)
(function () {
  const HEADERS_BASE = {
    "Content-Type": "application/json",
    "Referer": "https://www.alipan.com/",
    "Origin": "https://www.alipan.com",
    "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Safari/605.1.15"
  };

  function getAuth(sourceId, credential) {
    const cacheKey = "auth:" + sourceId;
    const cached = tapeamp.cacheGet(cacheKey);
    if (cached) {
      try { return JSON.parse(cached); } catch (e) {}
    }
    if (!credential) throw new Error("请填入阿里云盘 Refresh Token（或 OpenAPI Access Token）");

    // Try refreshing web/app refresh_token
    const res = tapeamp.fetch("https://auth.aliyundrive.com/v2/account/token", {
      method: "POST",
      headers: HEADERS_BASE,
      body: JSON.stringify({ grant_type: "refresh_token", refresh_token: credential.trim() })
    });
    let json = {};
    try { json = JSON.parse(res.body || "{}"); } catch (e) {}
    if (res.ok && json.access_token) {
      const auth = {
        accessToken: json.access_token,
        driveId: json.resource_drive_id || json.default_drive_id || ""
      };
      tapeamp.cacheSet(cacheKey, JSON.stringify(auth), Math.max(300, Number(json.expires_in || 7200) - 300));
      return auth;
    }

    // Fallback: treat credential directly as Bearer access_token
    const driveRes = tapeamp.fetch("https://openapi.alipan.com/adrive/v1.0/user/getDriveInfo", {
      method: "POST",
      headers: Object.assign({}, HEADERS_BASE, { "Authorization": "Bearer " + credential.trim() }),
      body: "{}"
    });
    let dj = {};
    try { dj = JSON.parse(driveRes.body || "{}"); } catch (e) {}
    if (driveRes.ok && (dj.resource_drive_id || dj.default_drive_id)) {
      const auth = { accessToken: credential.trim(), driveId: dj.resource_drive_id || dj.default_drive_id };
      tapeamp.cacheSet(cacheKey, JSON.stringify(auth), 1800);
      return auth;
    }
    throw new Error("阿里云盘 Token 验证失败：" + (json.message || dj.message || "请检查 Refresh Token 是否有效"));
  }

  globalThis.TapeAmpPlugin = {
    testConnection: function (args) {
      const auth = getAuth(args.sourceId, args.credential);
      return { ok: Boolean(auth.accessToken), message: "阿里云盘认证成功 (Drive: " + auth.driveId + ")" };
    },

    listDirectory: function (args) {
      const auth = getAuth(args.sourceId, args.credential);
      const rawPath = String(args.path || "/");
      const parentId = (rawPath === "/" || rawPath === "" || rawPath === "root") ? "root" : rawPath.replace(/^\/+/, "");
      const res = tapeamp.fetch("https://api.aliyundrive.com/adrive/v3/file/list", {
        method: "POST",
        headers: Object.assign({}, HEADERS_BASE, { "Authorization": "Bearer " + auth.accessToken }),
        body: JSON.stringify({
          drive_id: auth.driveId,
          parent_file_id: parentId,
          limit: 200,
          order_by: "name",
          order_direction: "ASC"
        })
      });
      let json = {};
      try { json = JSON.parse(res.body || "{}"); } catch (e) {}
      if (!res.ok) return { entries: [], error: json.message || ("HTTP " + res.status) };
      const items = (json.items || []).map(it => ({
        id: String(it.file_id),
        name: String(it.name),
        path: "/" + String(it.file_id),
        isDirectory: it.type === "folder",
        size: it.size ? Number(it.size) : null,
        coverURL: it.thumbnail || null
      }));
      return { entries: items };
    },

    resolveStreamURL: function (args) {
      const auth = getAuth(args.sourceId, args.credential);
      const fileId = String(args.fileId || "").replace(/^\/+/, "");
      const res = tapeamp.fetch("https://api.aliyundrive.com/v2/file/get_download_url", {
        method: "POST",
        headers: Object.assign({}, HEADERS_BASE, { "Authorization": "Bearer " + auth.accessToken }),
        body: JSON.stringify({
          drive_id: auth.driveId,
          file_id: fileId,
          expire_sec: 14400
        })
      });
      let json = {};
      try { json = JSON.parse(res.body || "{}"); } catch (e) {}
      if (!res.ok || !json.url) {
        throw new Error("阿里云盘获取直链失败: " + (json.message || res.status));
      }
      return {
        url: json.url,
        headers: {
          "Referer": "https://www.alipan.com/",
          "User-Agent": HEADERS_BASE["User-Agent"]
        },
        expiresInSeconds: 3600,
        size: json.size ? Number(json.size) : null
      };
    }
  };
})();
