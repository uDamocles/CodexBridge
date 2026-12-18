#!/usr/bin/env python3
"""Export only source files; exclude local settings, history and binaries."""
import argparse
import base64
import io
import os
import json
import gzip
import re
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FILES = {"README.md", "README.fr.md", "DISTRIBUTION.md", "OPEN_SOURCE.md", ".gitignore", ".gitattributes", ".codex-bridge.example.json", "codex-bridge", "LICENSE"}
DIRS = {"backend", "frontend", "scripts", "config", "docs", ".github", "packaging"}
EXCLUDED = {".git", ".idea", ".dart_tool", ".gradle", ".kotlin", "build", "bin", "codex_history", "node_modules", "__pycache__", ".widget_preview", "coverage", "Pods", ".symlinks", "ephemeral", "xcuserdata"}
PRIVATE = {"local.properties", "local.json", "google-services.json", "GoogleService-Info.plist", "firebase-service-account.json", "wireguard.json", "push-devices.json", "conversation-names.json", "conversation-catalog.json", "android-signing.properties", "codex-mobile-bridge", ".flutter-plugins-dependencies", ".DS_Store", ".codex-bridge.json", "install.conf", "key.properties"}
PRIVATE.update({
    "AGENTS.md", "settings.json", "codex-updates.json", "token-budgets.json", "weekly-reserve.json", "desktop.json", "eilik.json", "project-roots.json",
    "GeneratedPluginRegistrant.java", "credentials.json", "service-account.json",
    "local.xcconfig", ".netrc", ".npmrc", ".pypirc", "id_rsa", "id_ed25519",
})
EXCLUDED.update({".vscode", ".cxx", ".build", ".swiftpm", ".history", ".pub-cache", "DerivedData"})
SECRET = re.compile(
    rb"AIza[\w-]{35}|-----BEGIN (?:RSA |EC |OPENSSH |ENCRYPTED )?PRIVATE KEY-----|"
    rb"/" + rb"Users/[^/\s]+/|[A-Z]:[\\/]+Users[\\/]+[^\\/\s]+[\\/]|"
    rb"[A-Za-z0-9._%+-]+@(?:gmail|outlook|hotmail|icloud)\.com|"
    rb"(?:gh[pousr]_|github_pat_|sk-(?:proj-)?)[a-zA-Z0-9_-]{28,}|"
    rb'"type"\s*:\s*"service_account"|[\w.-]+@[^\s]+\.gserviceaccount\.com', re.I,
)


def private_values():
    # Match the current developer's paths and configuration without logging values.
    values = set()
    home = Path.home()
    if len(home.name) >= 5 and home.name not in {"runner", "ubuntu", "builder", "admin", "developer"}:
        values.add(home.name.encode().lower())
    local = ROOT / "config/local.json"
    if local.is_file():
        for key, value in json.loads(local.read_text()).items():
            if "FIREBASE" in key and isinstance(value, str) and len(value) >= 8:
                values.add(value.encode().lower())
    return values


def check_data(relative, data, values):
    content = public_scan_bytes(relative, data, values)
    lower = content.lower()
    if SECRET.search(content) or any(v in lower for v in values):
        raise ValueError(f"Contenu privé détecté dans {relative}. Export annulé.")


def public_scan_bytes(relative, data, values):
    if relative.suffix.lower() != ".svg":
        return data

    def embedded_image(match):
        # Scan the decoded image bytes. Random base64 strings can resemble API
        # keys even when the underlying image contains no credentials.
        decoded = base64.b64decode(re.sub(rb"\s+", b"", match.group(1)), validate=True)
        if SECRET.search(decoded) or any(v in decoded.lower() for v in values):
            raise ValueError(f"Contenu privé détecté dans une image de {relative}; export annulé.")
        return b"data:image/embedded;verified"

    return re.sub(rb"data:image/[a-zA-Z0-9.+-]+;base64,([A-Za-z0-9+/=\r\n]+)", embedded_image, data)


def included(relative):
    if relative.as_posix() in FILES:
        return True
    if relative.parts[0] not in DIRS or any(part in EXCLUDED for part in relative.parts):
        return False
    if relative.parts[0] == "config" and relative.name not in {"example.json", "android-signing.example.properties"}:
        return False
    if relative.parts[:2] == ("docs", "screenshots") and (
        len(relative.parts) != 4 or relative.parts[2] not in {"fr", "en"}
        or relative.name not in {
            "desktop-conversation.png", "desktop-documentation.png", "desktop-file-modal.png",
            "mobile-conversation-dark.png", "mobile-conversations.png", "mobile-new-conversation.png",
            "tablet-conversation.png", "tablet-conversations-panel.png", "tablet-preferences.png",
        }
    ):
        return False
    if relative.parts[:3] == ("docs", "branding", "proposals") and relative.suffix != ".md":
        return False
    if relative.name.startswith("._") or relative.suffix.lower() in {
        ".pem", ".key", ".sqlite", ".sqlite3", ".db", ".mobileprovision",
        ".xcuserstate", ".bak", ".orig", ".iml", ".ipa", ".dmg", ".deb",
        ".exe", ".gz", ".jsonl", ".ndjson", ".der", ".cer", ".p8", ".ovpn",
    }:
        return False
    return not (relative.name in PRIVATE or relative.name.startswith(".env") or relative.name.endswith((".local.json", ".token", ".log", ".pyc", ".apk", ".zip", ".aab", ".jks", ".keystore", ".p12", ".pfx")))


def test_link(relative, link):
    # Go tests share the production sources. Copying their current contents
    # would silently test stale files after the first edit in a fresh checkout.
    return (relative.parent == Path("backend/test") and relative.suffix == ".go"
            and link == "../" + relative.name)


def export(destination):
    entries = []
    values = private_values()
    def paths():
        for directory, folders, files in os.walk(ROOT):
            base = Path(directory)
            folders[:] = sorted(f for f in folders if f not in EXCLUDED and
                                (base != ROOT or f in DIRS))
            for filename in sorted(files):
                yield base / filename

    for path in paths():
        relative = path.relative_to(ROOT)
        if not path.is_file() or not included(relative):
            continue
        if path.is_symlink():
            link = os.readlink(path)
            if not test_link(relative, link) or path.resolve() != ROOT / "backend" / relative.name:
                raise ValueError(f"Lien non autorisé dans les sources : {relative}")
            entries.append((relative, None, False))
            continue
        check_data(relative, relative.as_posix().encode(), values)
        data = path.read_bytes()
        check_data(relative, data, values)
        entries.append((relative, data, path.stat().st_mode & 0o111 != 0))
    # Validate everything before creating an archive, so a failed scan leaves
    # no partially written source bundle containing private material.
    if destination.exists():
        raise ValueError("La destination existe déjà; choisissez un nouveau nom.")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with destination.open("xb") as file, gzip.GzipFile(
        filename="", fileobj=file, mode="wb", mtime=0
    ) as compressed, tarfile.open(fileobj=compressed, mode="w") as archive:
        for relative, data, executable in entries:
            info = tarfile.TarInfo("codex-bridge/" + relative.as_posix())
            if data is None:
                info.type = tarfile.SYMTYPE
                info.linkname = "../" + relative.name
                archive.addfile(info)
                continue
            info.size = len(data)
            info.mode = 0o755 if executable else 0o644
            info.mtime = 0
            archive.addfile(info, io.BytesIO(data))
    print(f"Export vérifié : {len(entries)} fichiers → {destination}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    try:
        export(args.destination.resolve())
    except (ValueError, OSError) as error:
        parser.exit(1, str(error) + "\n")
