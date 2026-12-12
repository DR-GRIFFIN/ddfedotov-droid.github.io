"""Командная строка: python -m jarvis <команда> (обычно через ./jarvis.sh)."""

from __future__ import annotations

import argparse
import asyncio
import logging
import re
import secrets
import shutil
import subprocess
import sys

from . import __version__
from .config import jarvis_home, load_config


def cmd_serve(args):
    from .server import serve

    serve(load_config())


def cmd_ask(args):
    """Задать вопрос прямо из терминала, без HTTP (для проверки)."""
    import aiohttp

    from .brain import Brain
    from .db import DB
    from .notify import Notifier
    from .tools import Toolbox
    import anthropic

    from .tools import blink, files, memory, network, purchases, thermostat

    cfg = load_config()

    async def run():
        async with aiohttp.ClientSession() as session:
            db = DB(cfg.db_path)
            claude = anthropic.AsyncAnthropic(api_key=cfg.anthropic_api_key)
            mon = network.NetworkMonitor(cfg.network, db, Notifier(cfg.notify, session), session)
            toolbox = Toolbox(
                thermostat.make_tools(cfg.thermostat)
                + blink.make_tools(blink.BlinkService(cfg.blink, cfg.blink_credentials_path, session))
                + network.make_tools(mon)
                + files.make_tools(cfg.files)
                + purchases.make_tools(purchases.Purchases(cfg.purchases, db, claude, cfg.model))
                + memory.make_tools(db)
            )
            result = await Brain(cfg, db, toolbox, client=claude).ask(" ".join(args.text), source="cli")
            print(result["reply"])
            if result["tools"]:
                print(f"(инструменты: {', '.join(result['tools'])})")

    asyncio.run(run())


def cmd_receipts(args):
    """Загрузить новые чеки из папки сейчас и показать итог."""
    import anthropic

    from .db import DB
    from .tools.purchases import Purchases

    cfg = load_config()
    if not cfg.purchases.enabled or not cfg.purchases.folder:
        sys.exit("Чеки не подключены: заполните раздел [purchases] в config.toml (docs/purchases.md).")

    async def run():
        p = Purchases(cfg.purchases, DB(cfg.db_path), anthropic.AsyncAnthropic(api_key=cfg.anthropic_api_key), cfg.model)
        print(f"Папка: {p.folder}, файлов-кандидатов: {len(p.candidates())}")
        n = await p.import_new()
        rows = p.db.query("SELECT status, COUNT(*) n FROM receipts GROUP BY status")
        print(f"Загружено новых: {n}. В базе: " + ", ".join(f"{r['status']}={r['n']}" for r in rows))
        for r in p.db.query("SELECT file, error FROM receipts WHERE status = 'error' ORDER BY id DESC LIMIT 5"):
            print(f"  ошибка: {Path(r['file']).name}: {r['error']}")

    from pathlib import Path

    asyncio.run(run())


def funnel_url() -> str | None:
    """Адрес Tailscale Funnel этого Mac, если он включён."""
    import os

    for exe in (shutil.which("tailscale"), "/Applications/Tailscale.app/Contents/MacOS/Tailscale"):
        if exe and os.path.exists(exe):
            out = subprocess.run([exe, "funnel", "status"], capture_output=True, text=True).stdout
            m = re.search(r"https://[\w.-]+\.ts\.net(?::\d+)?", out)
            if m:
                return m.group(0)
    return None


def cmd_shortcut(args):
    """Готовая подписанная команда «Джарвис» для iPhone на Рабочем столе."""
    from pathlib import Path

    from .shortcut import write_signed

    cfg = load_config()
    url = args.url or funnel_url()
    if not url:
        sys.exit("Не нашёл адрес Funnel. Укажите его: ./jarvis.sh shortcut https://oldmac.….ts.net")
    if len(cfg.access_key) < 24:
        sys.exit("В config.toml нет ключа доступа: ./jarvis.sh key")
    out = write_signed(url, cfg.access_key, Path.home() / "Desktop" / "Джарвис.shortcut")
    print(f"Готово: {out}")
    print(f"Адрес сервера в команде: {url}")
    print("Отправьте файл на iPhone через AirDrop (правый клик → Поделиться → AirDrop) и нажмите «Добавить команду».")
    print("В файле лежит ключ доступа — никому его не пересылайте.")


def cmd_blink_login(args):
    from .tools.blink import interactive_login

    ok = asyncio.run(interactive_login(load_config().blink_credentials_path))
    sys.exit(0 if ok else 1)


def cmd_key(args):
    """Показать ключ доступа или создать новый (--new)."""
    path = jarvis_home() / "config.toml"
    if not path.exists():
        sys.exit("Нет ~/.jarvis/config.toml. Сначала запустите install.sh.")
    text = path.read_text(encoding="utf-8")
    m = re.search(r'^access_key\s*=\s*"([^"]*)"', text, re.M)
    if args.new or not m or len(m.group(1)) < 24:
        key = secrets.token_urlsafe(32)
        line = f'access_key = "{key}"'
        text = re.sub(r"^access_key\s*=.*$", line, text, flags=re.M) if m else line + "\n" + text
        path.write_text(text, encoding="utf-8")
        print("Создан новый ключ доступа. Обновите его в команде на часах и на веб-странице,")
        print("затем перезапустите сервер: ./jarvis.sh restart")
    else:
        key = m.group(1)
    print(f"\nКлюч доступа: {key}\n")


def cmd_doctor(args):
    """Проверка настроек."""
    cfg = load_config()
    ok = True

    def line(good: bool | None, text: str):
        nonlocal ok
        mark = {True: "✅", False: "❌", None: "➖"}[good]
        if good is False:
            ok = False
        print(f"{mark} {text}")

    print(f"Джарвис {__version__}, настройки: {jarvis_home() / 'config.toml'}\n")
    line(bool(cfg.anthropic_api_key), "Ключ Claude API указан" if cfg.anthropic_api_key else "Нет anthropic_api_key")
    line(len(cfg.access_key) >= 24, "Ключ доступа указан" if cfg.access_key else "Нет access_key (./jarvis.sh key)")
    line(None, f"Модель: {cfg.model}, effort: {cfg.effort}, порт: {cfg.port}")

    if cfg.thermostat.enabled:
        if shutil.which("shortcuts"):
            names = subprocess.run(["shortcuts", "list"], capture_output=True, text=True).stdout.splitlines()
            for n in (cfg.thermostat.shortcut_status, cfg.thermostat.shortcut_set_temperature, cfg.thermostat.shortcut_set_mode):
                line(n in names, f"Команда «{n}»" + ("" if n in names else " не найдена (docs/ecobee.md)"))
        else:
            line(False, "Термостат включён, но утилиты shortcuts нет (нужна macOS 12+)")
    else:
        line(None, "Термостат выключен")

    if cfg.blink.enabled:
        exists = cfg.blink_credentials_path.exists()
        line(exists, "Вход в Blink выполнен" if exists else "Blink включён, но вход не выполнен: ./jarvis.sh blink-login")
    else:
        line(None, "Blink выключен")

    for folder in cfg.files.folders:
        from pathlib import Path

        p = Path(folder).expanduser()
        line(p.is_dir(), f"Папка для чтения: {p}" + ("" if p.is_dir() else " — не найдена"))
    if not cfg.files.folders:
        line(None, "Доступ к файлам не настроен")

    if cfg.purchases.enabled:
        from pathlib import Path

        folder = Path(cfg.purchases.folder).expanduser()
        line(folder.is_dir(), f"Папка с чеками: {folder}" + ("" if folder.is_dir() else " — не найдена (Google Drive запущен?)"))
    else:
        line(None, "Чеки выключены")
    line(None, "Уведомления ntfy: " + ("включены" if cfg.notify.ntfy_topic else "выключены"))
    print("\nВсё в порядке." if ok else "\nЕсть что поправить (см. ❌ выше).")
    sys.exit(0 if ok else 1)


def main(argv=None):
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
    for noisy in ("httpx", "httpx2", "blinkpy"):
        logging.getLogger(noisy).setLevel(logging.WARNING)
    p = argparse.ArgumentParser(prog="jarvis", description="Джарвис: голосовой ассистент на Claude")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("serve", help="запустить сервер").set_defaults(fn=cmd_serve)
    a = sub.add_parser("ask", help="задать вопрос из терминала")
    a.add_argument("text", nargs="+")
    a.set_defaults(fn=cmd_ask)
    sub.add_parser("blink-login", help="войти в Blink").set_defaults(fn=cmd_blink_login)
    sub.add_parser("receipts", help="загрузить новые чеки из папки").set_defaults(fn=cmd_receipts)
    sh = sub.add_parser("shortcut", help="создать команду «Джарвис» для iPhone")
    sh.add_argument("url", nargs="?", help="адрес сервера (по умолчанию — из Tailscale Funnel)")
    sh.set_defaults(fn=cmd_shortcut)
    k = sub.add_parser("key", help="показать или создать ключ доступа")
    k.add_argument("--new", action="store_true", help="создать новый ключ (старый перестанет работать)")
    k.set_defaults(fn=cmd_key)
    sub.add_parser("doctor", help="проверить настройки").set_defaults(fn=cmd_doctor)
    args = p.parse_args(argv)
    args.fn(args)


if __name__ == "__main__":
    main()
