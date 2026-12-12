"""Готовая команда «Джарвис» для приложения «Команды» на iPhone и Apple Watch.

Команда: продиктовать вопрос → отправить на сервер → произнести и показать ответ.
Файл собирается на Mac (там известны адрес и ключ) и подписывается утилитой
macOS `shortcuts sign`, иначе iPhone его не примет. Дальше — AirDrop на iPhone.

Внимание: в файле лежит ключ доступа. Не пересылайте его никому.
"""

from __future__ import annotations

import plistlib
import shutil
import subprocess
import tempfile
import uuid
from pathlib import Path

OBJ = "￼"  # место в тексте, куда «Команды» подставляют переменную


def _text(value: str) -> dict:
    return {"Value": {"string": value}, "WFSerializationType": "WFTextTokenString"}


def _var_text(output_name: str, output_uuid: str) -> dict:
    """Текстовое поле, целиком состоящее из результата другого действия."""
    return {
        "Value": {
            "string": OBJ,
            "attachmentsByRange": {
                "{0, 1}": {"OutputName": output_name, "OutputUUID": output_uuid, "Type": "ActionOutput"}
            },
        },
        "WFSerializationType": "WFTextTokenString",
    }


def _var(output_name: str, output_uuid: str) -> dict:
    return {
        "Value": {"OutputName": output_name, "OutputUUID": output_uuid, "Type": "ActionOutput"},
        "WFSerializationType": "WFTextTokenAttachment",
    }


def _dict_field(items: list[tuple[str, dict]]) -> dict:
    return {
        "Value": {
            "WFDictionaryFieldValueItems": [
                {"WFItemType": 0, "WFKey": _text(key), "WFValue": value} for key, value in items
            ]
        },
        "WFSerializationType": "WFDictionaryFieldValue",
    }


def build(server_url: str, access_key: str, source: str = "phone") -> dict:
    """Описание команды в формате приложения «Команды» (до подписи)."""
    dictated, response, reply = (str(uuid.uuid4()).upper() for _ in range(3))
    api = server_url.rstrip("/") + "/api/ask"
    actions = [
        {
            "WFWorkflowActionIdentifier": "is.workflow.actions.dictatetext",
            "WFWorkflowActionParameters": {
                "UUID": dictated,
                "WFSpeechLanguage": "ru-RU",
                "WFDictateTextStopListening": "After Pause",
            },
        },
        {
            "WFWorkflowActionIdentifier": "is.workflow.actions.downloadurl",
            "WFWorkflowActionParameters": {
                "UUID": response,
                "WFURL": api,
                "WFHTTPMethod": "POST",
                "ShowHeaders": True,
                "WFHTTPHeaders": _dict_field([("Authorization", _text(f"Bearer {access_key}"))]),
                "WFHTTPBodyType": "JSON",
                "WFJSONValues": _dict_field([
                    ("text", _var_text("Dictated Text", dictated)),
                    ("source", _text(source)),
                ]),
            },
        },
        {
            "WFWorkflowActionIdentifier": "is.workflow.actions.getvalueforkey",
            "WFWorkflowActionParameters": {
                "UUID": reply,
                "WFInput": _var("Contents of URL", response),
                "WFDictionaryKey": "reply",
            },
        },
        {
            "WFWorkflowActionIdentifier": "is.workflow.actions.speaktext",
            "WFWorkflowActionParameters": {
                "WFText": _var_text("Dictionary Value", reply),
                "WFSpeakTextLanguage": "ru-RU",
            },
        },
        {
            "WFWorkflowActionIdentifier": "is.workflow.actions.showresult",
            "WFWorkflowActionParameters": {"Text": _var_text("Dictionary Value", reply)},
        },
    ]
    return {
        "WFWorkflowClientVersion": "2607.0.2",
        "WFWorkflowMinimumClientVersion": 900,
        "WFWorkflowMinimumClientVersionString": "900",
        "WFWorkflowIcon": {"WFWorkflowIconStartColor": 463140863, "WFWorkflowIconGlyphNumber": 59511},
        "WFWorkflowImportQuestions": [],
        "WFWorkflowInputContentItemClasses": [],
        "WFWorkflowTypes": ["Watch"],
        "WFWorkflowHasShortcutInputVariables": False,
        "WFWorkflowActions": actions,
    }


def write_signed(server_url: str, access_key: str, out_path: Path) -> Path:
    """Собирает и подписывает команду. Нужна macOS с утилитой shortcuts."""
    exe = shutil.which("shortcuts")
    if not exe:
        raise SystemExit("Подписать команду можно только на Mac (нужна утилита shortcuts).")
    with tempfile.TemporaryDirectory() as tmp:
        unsigned = Path(tmp) / "unsigned.shortcut"
        with unsigned.open("wb") as f:
            plistlib.dump(build(server_url, access_key), f, fmt=plistlib.FMT_BINARY)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        proc = subprocess.run(
            [exe, "sign", "--mode", "anyone", "--input", str(unsigned), "--output", str(out_path)],
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0 or not out_path.exists():
            raise SystemExit(f"shortcuts sign не смог подписать команду: {proc.stderr.strip() or proc.returncode}")
    out_path.chmod(0o600)
    return out_path
