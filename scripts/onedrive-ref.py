#!/usr/bin/env python3
"""TriCap OneDrive references. No cloud requests without explicit --cloud.

The sender uploads only an explicitly selected snapshot into a dedicated cloud folder.
The Mini reader is read-only. Rclone handles interactive OAuth and renewal. Tokens never appear in command arguments,
clipboard references, diagnostics, or stdout. All configuration is outside the repository.
"""
import argparse
import base64
import configparser
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

HOME = Path.home() / "Library/Application Support/TriCap/OneDrive"
REMOTE = "tricap-onedrive"
FOLDER = "TriCap-References"
MAX_BYTES = 50 * 1024 * 1024


class RefError(Exception):
    pass


def private_write(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    os.chmod(path.parent, 0o700)
    fd, temp = tempfile.mkstemp(dir=path.parent, prefix=".write-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            stream.write(value)
        os.chmod(temp, 0o600)
        os.replace(temp, path)
    finally:
        if os.path.exists(temp):
            os.unlink(temp)


def output(value):
    print(json.dumps(value, ensure_ascii=False, separators=(",", ":")).replace("`", "\\u0060"), flush=True)


def load_config(home):
    path = home / "config.json"
    if not path.exists():
        raise RefError("尚未配置 OneDrive：请先运行 configure 和 authorize。")
    config = json.loads(path.read_text())
    if config.get("folder") != FOLDER:
        raise RefError("引用目录配置不匹配。")
    return config


def safe_name(name):
    name = re.sub(r'[<>:"/\\|?*\x00-\x1f]', "_", name).strip(" .")
    suffix = Path(name).suffix
    if len(suffix) > 20:
        suffix = ""
    stem = name[:-len(suffix)] if suffix else name
    remaining = 280 - len(suffix.encode("utf-16-le"))
    stem = stem.encode("utf-16-le")[:remaining].decode("utf-16-le", errors="ignore")
    return (stem or "document") + suffix


def digest(path):
    result = hashlib.sha256()
    with open(path, "rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


def stage_file(source, config):
    source = Path(source).expanduser()
    if source.is_symlink() or not source.is_file():
        raise RefError("请选择已保存的普通文件；文件夹和符号链接不上传。")
    before = source.stat()
    if before.st_size > MAX_BYTES:
        raise RefError("本次单文件上限为 50 MiB。")
    root = Path(config["stagingRoot"]).expanduser()
    if not root.is_dir():
        root.mkdir(parents=True, mode=0o700)
    folder = root / FOLDER
    if folder.is_symlink():
        raise RefError("引用目录不能是符号链接。")
    folder.mkdir(exist_ok=True)
    # Copy outside the synced tree first, then publish by one atomic rename. OneDrive never
    # sees a partially copied payload. Hash the copied bytes, not a separately read source.
    fd, temporary = tempfile.mkstemp(dir=root.parent, prefix=".tricap-snapshot-")
    try:
        with os.fdopen(fd, "wb") as target, source.open("rb") as origin:
            shutil.copyfileobj(origin, target, 1024 * 1024)
        after = source.stat()
        if (before.st_size, before.st_mtime_ns, before.st_ino) != (after.st_size, after.st_mtime_ns, after.st_ino):
            raise RefError("文件在复制期间发生变化，请保存后重试。")
        sha = digest(temporary)
        destination = folder / (sha + "-" + safe_name(source.name))
        if destination.exists():
            if destination.is_symlink() or digest(destination) != sha:
                raise RefError("引用目录中的同名副本校验失败。")
        else:
            os.replace(temporary, destination)
        return destination, sha
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def storage_url_allowed(url):
    parsed = urllib.parse.urlsplit(url)
    host = (parsed.hostname or "").lower()
    return parsed.scheme == "https" and not parsed.username and not parsed.password and (
        host.endswith(".1drv.com") or host.endswith(".sharepoint.com") or
        host == "storage.live.com" or host.endswith(".storage.live.com") or
        host == "my.microsoftpersonalcontent.com")


class StorageRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if not storage_url_allowed(newurl):
            raise RefError("拒绝下载地址跳转到其他服务或非 HTTPS 地址。")
        redirected = super().redirect_request(req, fp, code, msg, headers, newurl)
        if redirected:
            redirected.remove_header("Authorization")
        return redirected


def open_storage(url):
    return urllib.request.build_opener(StorageRedirect()).open(url, timeout=30)


class Graph:
    def __init__(self, home, config, limit=16):
        self.home, self.config, self.limit, self.calls = home, config, limit, 0

    def token(self):
        config_path = self.home / "rclone.conf"
        parser = configparser.ConfigParser(interpolation=None)
        parser.read(config_path)
        if not parser.has_section(REMOTE):
            raise RefError("OneDrive 尚未授权。")
        token = json.loads(parser[REMOTE]["token"])
        expiry = dt.datetime.fromisoformat(token["expiry"].replace("Z", "+00:00"))
        if expiry.timestamp() < time.time() + 90:
            # Let rclone use its own registered client to renew its own grant. Only stat the
            # dedicated root; stdout/stderr can contain private data and are never forwarded.
            result = subprocess.run([
                self.config["rclone"], "lsjson", REMOTE + ":", "--stat",
                "--config", str(config_path), "--retries", "1", "--low-level-retries", "1",
            ], stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
            if result.returncode:
                raise RefError("OneDrive 授权续期失败，请重新授权。")
            parser.read(config_path)
            token = json.loads(parser[REMOTE]["token"])
        return token["access_token"]

    def request(self, path, method="GET", body=None):
        self.calls += 1
        if self.calls > self.limit:
            raise RefError("已到本次云端请求上限，请稍后重试。")
        url = "https://graph.microsoft.com/v1.0/" + path.lstrip("/")
        headers = {"Authorization": "Bearer " + self.token()}
        if isinstance(body, dict):
            body = json.dumps(body).encode()
            headers["Content-Type"] = "application/json"
        elif body is not None:
            headers["Content-Type"] = "application/octet-stream"
        req = urllib.request.Request(url, data=body, method=method, headers=headers)
        opener = urllib.request.build_opener(NoRedirect())
        try:
            with opener.open(req, timeout=20) as response:
                return json.load(response)
        except urllib.error.HTTPError as error:
            if error.code == 302:
                return {"download": error.headers.get("Location")}
            if error.code == 404:
                return None
            # No response bodies or complete URLs: these can contain user data or credentials.
            raise RefError("OneDrive 请求未完成（HTTP %d）。" % error.code) from None

    def metadata(self, relative):
        return self.request("me/drive/root:/" + urllib.parse.quote(relative, safe="/") +
                            "?$select=id,name,webUrl,size,file,folder,parentReference,cTag,eTag,pendingOperations")


def upload_snapshot(path, config, graph):
    if config.get("role") != "sender":
        raise RefError("本机是只读配置，不能上传文件。")
    existing = graph.metadata(FOLDER + "/" + path.name)
    if existing:
        if existing.get("size") != path.stat().st_size or not existing.get("file"):
            raise RefError("同名云端对象与本地副本不匹配，保留云端对象。")
        return
    folder = graph.metadata(FOLDER)
    if not folder:
        folder = graph.request("me/drive/root/children", method="POST", body={
            "name": FOLDER, "folder": {}, "@microsoft.graph.conflictBehavior": "fail"})
    if not folder or "folder" not in folder:
        raise RefError("OneDrive 专用引用目录不可用。")
    encoded = "drives/%s/items/%s:/%s:/content" % (
        urllib.parse.quote(config["driveId"], safe=""), urllib.parse.quote(folder["id"], safe=""),
        urllib.parse.quote(path.name, safe=""))
    # Never overwrite an object discovered above. The hash-derived name is specific to these
    # selected bytes; the conditional header protects the create against concurrent writers.
    graph.request(encoded + "?%40microsoft.graph.conflictBehavior=fail", method="PUT", body=path.read_bytes())


def reference_for(path, config, graph, attempts=6, pause=time.sleep):
    path = Path(path).resolve()
    root = (Path(config["stagingRoot"]) / FOLDER).resolve()
    if path.parent != root or not path.is_file():
        raise RefError("只解析专用引用目录中的文件。")
    sha = digest(path)
    if not path.name.startswith(sha + "-"):
        raise RefError("本地引用副本已修改，请重新选择原文件生成引用。")
    size = path.stat().st_size
    for index in range(attempts):
        item = graph.metadata(FOLDER + "/" + path.name)
        if item and not item.get("pendingOperations") and item.get("file") and item.get("size") == size:
            # This is cloud metadata readiness, not a content-integrity claim. Mini verifies
            # the downloaded bytes against the copied snapshot's SHA-256 before using them.
            ref = {"kind": "onedrive-file", "schemaVersion": 1, "mode": "snapshot",
                   "sourceHost": os.uname().nodename, "name": path.name[65:], "url": item["webUrl"],
                   "driveId": item["parentReference"]["driveId"], "itemId": item["id"],
                   "parentId": item["parentReference"]["id"], "size": size, "sha256": sha,
                   "cTag": item.get("cTag"), "eTag": item.get("eTag")}
            validate_reference(ref)
            return ref
        if index + 1 < attempts:
            pause(2)
    raise RefError("OneDrive 尚未完成上传，请保持客户端运行，稍后再复制链接。")


def validate_reference(ref):
    if ref.get("kind") != "onedrive-file" or ref.get("schemaVersion") != 1 or ref.get("mode") != "snapshot":
        raise RefError("不支持的文件引用格式。")
    if not re.fullmatch(r"[a-f0-9]{64}", str(ref.get("sha256", ""))):
        raise RefError("文件指纹无效。")
    if type(ref.get("size")) is not int or not 0 <= ref["size"] <= MAX_BYTES:
        raise RefError("文件大小超出限制。")
    if not isinstance(ref.get("name"), str) or not ref["name"] or len(ref["name"]) > 512:
        raise RefError("文件名无效。")
    for key in ("driveId", "itemId", "parentId"):
        if not isinstance(ref.get(key), str) or not ref[key] or len(ref[key]) > 300:
            raise RefError("云端对象标识无效。")
    parsed = urllib.parse.urlsplit(ref.get("url", ""))
    host = (parsed.hostname or "").lower()
    if parsed.scheme != "https" or parsed.username or parsed.password or not (
        host == "onedrive.live.com" or host == "1drv.ms" or host.endswith(".sharepoint.com")
    ):
        raise RefError("文件网页链接不属于支持的 OneDrive 地址。")


def download_reference(ref, home, config, graph):
    validate_reference(ref)
    if ref["driveId"] != config.get("driveId"):
        raise RefError("引用不属于本机已授权的 OneDrive。")
    encoded = "drives/%s/items/%s" % tuple(urllib.parse.quote(ref[key], safe="") for key in ("driveId", "itemId"))
    item = graph.request(encoded + "?$select=id,name,size,file,parentReference,cTag,eTag")
    if not item or not item.get("file") or item.get("size") != ref["size"]:
        raise RefError("云端文件已删除、替换或大小不同。")
    if item.get("parentReference", {}).get("id") != ref["parentId"]:
        raise RefError("云端文件位置已变化。")
    if ref.get("cTag") and item.get("cTag") != ref["cTag"]:
        raise RefError("云端内容版本已变化，请重新引用。")
    cache = home / "cache"
    if cache.is_symlink():
        raise RefError("缓存目录不能是符号链接。")
    cache.mkdir(parents=True, exist_ok=True, mode=0o700)
    destination = cache / (ref["sha256"] + "-" + safe_name(ref.get("name", "document")))
    if destination.is_symlink():
        raise RefError("缓存位置不能是符号链接。")
    if destination.exists() and digest(destination) == ref["sha256"]:
        return destination
    location = graph.request(encoded + "/content")
    url = (location or {}).get("download", "")
    if not storage_url_allowed(url):
        raise RefError("OneDrive 未返回受支持的 HTTPS 下载地址。")
    fd, temp = tempfile.mkstemp(dir=cache, prefix=".download-")
    try:
        # Never forward the Graph bearer token to the storage/download host.
        with os.fdopen(fd, "wb") as target, open_storage(url) as response:
            count = 0
            while True:
                block = response.read(min(1024 * 1024, ref["size"] + 1 - count))
                if not block:
                    break
                count += len(block)
                if count > ref["size"]:
                    raise RefError("下载内容超过引用声明大小。")
                target.write(block)
        if count != ref["size"] or digest(temp) != ref["sha256"]:
            raise RefError("下载校验失败，未交付文件。")
        os.replace(temp, destination)
        return destination
    finally:
        if os.path.exists(temp):
            os.unlink(temp)


def authorization_token(raw):
    """rclone returns raw JSON without options, an encoded config map with options."""
    match = re.search(r"--->\s*\n(.*?)\n<---End paste", raw, re.DOTALL)
    if not match:
        raise RefError("未收到完整的微软授权结果。")
    payload = match.group(1).strip()
    try:
        value = json.loads(payload)
    except ValueError:
        try:
            value = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
        except (ValueError, UnicodeDecodeError):
            raise RefError("无法解析微软授权结果。") from None
    if isinstance(value, dict) and "token" in value:
        value = json.loads(value["token"]) if isinstance(value["token"], str) else value["token"]
    if not isinstance(value, dict) or not all(value.get(key) for key in ("access_token", "refresh_token", "expiry")):
        raise RefError("未取得可续期的微软授权。")
    return value


def authorization_options(role):
    scopes = "Files.ReadWrite offline_access" if role == "sender" else "Files.Read offline_access"
    # In rclone 1.76, true replaces custom scopes with a broad default list. A custom
    # list already excludes Sites.Read.All, so keep this legacy compatibility switch off.
    return {"access_scopes": scopes, "disable_site_permission": "false"}


def authorize(home, config):
    binary = config["rclone"]
    if not Path(binary).is_file():
        raise RefError("未找到 rclone，请先安装并设置其路径。")
    settings = authorization_options(config.get("role"))
    scopes = settings["access_scopes"]
    options = base64.urlsafe_b64encode(json.dumps(settings).encode()).decode().rstrip("=")
    process = subprocess.Popen([binary, "authorize", "onedrive", options, "--auth-no-open-browser"],
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    lines = []
    try:
        for line in process.stdout:
            match = re.search(r'http://(?:127\.0\.0\.1|localhost):53682/auth\?[^\s"<>]+', line)
            if match:
                description = "读取和写入" if config.get("role") == "sender" else "只读"
                output({"authorizationUrl": match.group(0), "message": "请在浏览器完成微软登录，并允许文件" + description + "。"})
            lines.append(line)
        if process.wait() != 0:
            raise RefError("微软授权未完成。")
        token = authorization_token("".join(lines))
        parser = configparser.ConfigParser(interpolation=None)
        parser[REMOTE] = {"type": "onedrive", "token": json.dumps(token),
                          "access_scopes": scopes, "disable_site_permission": "false"}
        import io
        buffer = io.StringIO()
        parser.write(buffer)
        private_write(home / "rclone.conf", buffer.getvalue())
        graph = Graph(home, config)
        drive = graph.request("me/drive?$select=id,driveType")
        if not drive:
            raise RefError("未找到 OneDrive。")
        parser[REMOTE]["drive_id"] = drive["id"]
        parser[REMOTE]["drive_type"] = drive["driveType"]
        buffer = io.StringIO()
        parser.write(buffer)
        private_write(home / "rclone.conf", buffer.getvalue())
        config["driveId"] = drive["id"]
        private_write(home / "config.json", json.dumps(config, ensure_ascii=False, indent=2))
        output({"authorized": True, "scope": scopes, "role": config.get("role", "reader"), "cloudRequests": graph.calls})
    finally:
        if process.poll() is None:
            process.terminate()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--home", type=Path, default=HOME)
    parser.add_argument("--cloud", action="store_true", help="explicitly allow bounded OneDrive requests")
    sub = parser.add_subparsers(dest="command", required=True)
    setup = sub.add_parser("configure")
    setup.add_argument("--role", choices=["sender", "reader"], default="reader")
    setup.add_argument("--rclone", default="/opt/homebrew/bin/rclone")
    sub.add_parser("status")
    sub.add_parser("authorize")
    for name in ("stage", "resolve"):
        child = sub.add_parser(name)
        child.add_argument("path")
    read = sub.add_parser("read")
    read.add_argument("reference", help="JSON file, or - for stdin")
    args = parser.parse_args()
    home = args.home.expanduser()
    if args.command == "configure":
        if (home / "config.json").exists():
            raise RefError("配置已存在，保留原配置。")
        private_write(home / "config.json", json.dumps({"folder": FOLDER, "stagingRoot": str(home / "outbox"),
                      "role": args.role, "rclone": args.rclone}, ensure_ascii=False, indent=2))
        output({"configured": True, "cloudRequests": 0})
        return
    if args.command == "status":
        output({"configured": (home / "config.json").is_file(),
                "authorized": (home / "rclone.conf").is_file(), "cloudRequests": 0})
        return
    if not args.cloud:
        raise RefError("此操作会访问 OneDrive；需明确传入 --cloud。")
    config = load_config(home)
    if args.command == "authorize":
        authorize(home, config)
        return
    graph = Graph(home, config)
    if args.command in ("stage", "resolve"):
        if args.command == "stage" and config.get("role") != "sender":
            raise RefError("本机是只读配置，不能上传文件。")
        path = stage_file(args.path, config)[0] if args.command == "stage" else Path(args.path)
        if args.command == "stage":
            upload_snapshot(path, config, graph)
        output(reference_for(path, config, graph))
    else:
        ref = json.loads(sys.stdin.read() if args.reference == "-" else Path(args.reference).read_text())
        destination = download_reference(ref, home, config, graph)
        output({"path": str(destination), "sha256": ref["sha256"], "verified": True, "cloudRequests": graph.calls})


if __name__ == "__main__":
    try:
        main()
    except (RefError, OSError, ValueError, KeyError, subprocess.TimeoutExpired, urllib.error.URLError) as error:
        # Known errors are intentionally short and contain no credential-bearing HTTP details.
        message = str(error) if isinstance(error, RefError) else "OneDrive 文件引用未完成，请检查本地配置、授权与连接。"
        output({"error": message})
        sys.exit(1)
