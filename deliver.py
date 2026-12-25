#!/usr/bin/env python3
"""上がったビルドを内部テスターに届くところまで見届ける。GitHub Actions の中だけで動く（鍵がそこにしか無いため）。

処理が VALID になるのを待つ → 内部グループに入れる → internalBuildState が IN_BETA_TESTING になるのを待つ。
READY_FOR_BETA_TESTING はまだ配信されていない状態なので、完了にしない。
ログは公開される。状態の名前だけを出し、鍵・JWT・テスターの情報は出さない。
"""
import base64, json, os, subprocess, sys, tempfile, time, urllib.error, urllib.parse, urllib.request

API = "https://api.appstoreconnect.apple.com"
b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def raw(der):
    """openssl の DER 署名を、JWT が求める r と s の並び（64バイト）へ。"""
    at = 2 if der[1] < 128 else 3; out = b""
    for _ in range(2):
        n = der[at + 1]; out += der[at + 2:at + 2 + n].lstrip(b"\0").rjust(32, b"\0"); at += 2 + n
    return out


class Asc:
    def __init__(self, pem): self.pem, self.until, self.jwt = pem, 0, ""

    def token(self):
        now = int(time.time())
        if now > self.until - 120:
            head = {"alg": "ES256", "kid": os.environ["ASC_KEY_ID"], "typ": "JWT"}; body = {"iss": os.environ["ASC_ISSUER_ID"], "iat": now - 10, "exp": now + 900, "aud": "appstoreconnect-v1"}
            text = b64(json.dumps(head).encode()) + "." + b64(json.dumps(body).encode())
            sign = subprocess.run(["openssl", "dgst", "-sha256", "-sign", self.pem], input=text.encode(), capture_output=True, check=True).stdout
            self.jwt, self.until = text + "." + b64(raw(sign)), now + 900
        return self.jwt

    def call(self, path, body=None, **query):
        url = API + path + ("?" + urllib.parse.urlencode(query) if query else ""); last = ""
        for n in range(6):
            q = urllib.request.Request(url, None if body is None else json.dumps(body).encode(), {"Authorization": "Bearer " + self.token(), "Content-Type": "application/json"})
            try:
                with urllib.request.urlopen(q, timeout=60) as r: t = r.read(); return json.loads(t) if t.strip() else {}
            except urllib.error.HTTPError as e:
                try: last = "; ".join(f"{x.get('code')}: {x.get('title')}" for x in json.loads(e.read())["errors"])
                except Exception: last = ""
                last = f"HTTP {e.code} {last}"
                if e.code < 500 and e.code != 429: break
            except OSError as e: last = type(e).__name__
            time.sleep(10 * (n + 1))
        sys.exit(f"App Store Connect が応じません（{path.split('/')[2]}）: {last}")


def wait(what, look, good, bad, minutes):
    """look() が good になるまで見る。bad に落ちたら、待っても変わらないので止まる。"""
    end, last = time.time() + 60 * minutes, None
    while True:
        now = look()
        if now != last: print(time.strftime("%H:%M:%S"), what, now, flush=True); last = now
        if now == good: return
        if now in bad: sys.exit(f"{what} が {now} で止まりました")
        if time.time() > end: sys.exit(f"{what} が {minutes}分たっても {good} になりません（今は {now}）")
        time.sleep(20)


def main(number):
    app, name = os.environ["APP_ID"], os.environ["GROUP"]
    with tempfile.NamedTemporaryFile(suffix=".p8") as f:
        f.write(base64.b64decode(os.environ["ASC_KEY_CONTENT"])); f.flush(); asc, build = Asc(f.name), {}

        def processing():
            d = asc.call("/v1/builds", **{"filter[app]": app, "filter[version]": number, "fields[builds]": "version,processingState,expired", "limit": 5})["data"]
            if len(d) > 1: sys.exit(f"ビルド {number} が{len(d)}つあります")
            if not d: return "まだ現れない"
            build.update(d[0]); return d[0]["attributes"]["processingState"]
        wait("processingState", processing, "VALID", ("FAILED", "INVALID"), 60); bid = build["id"]

        group = [g for g in asc.call("/v1/betaGroups", **{"filter[app]": app, "fields[betaGroups]": "name,isInternalGroup", "limit": 200})["data"] if g["attributes"]["name"] == name and g["attributes"]["isInternalGroup"]]
        if len(group) != 1: sys.exit(f"内部グループ「{name}」が{len(group)}つ見つかりました")
        gid = group[0]["id"]; inside = lambda: any(b["id"] == bid for b in asc.call("/v1/builds", **{"filter[betaGroups]": gid, "filter[version]": number, "fields[builds]": "version"})["data"])
        if not inside(): asc.call(f"/v1/betaGroups/{gid}/relationships/builds", {"data": [{"type": "builds", "id": bid}]})
        wait("内部グループ", lambda: "入った" if inside() else "まだ", "入った", (), 10)
        wait("internalBuildState", lambda: asc.call(f"/v1/builds/{bid}/buildBetaDetail")["data"]["attributes"]["internalBuildState"], "IN_BETA_TESTING",
             ("PROCESSING_EXCEPTION", "MISSING_EXPORT_COMPLIANCE", "EXPIRED"), 40)
    print(f"DELIVERED {number} IN_BETA_TESTING")


if __name__ == "__main__": main(sys.argv[1])
