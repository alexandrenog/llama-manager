"""Small translation helper for llama-manager.

Each locale is a JSON file in the ``locales`` directory named after its
language code (for example ``en.json`` and ``pt-BR.json``). The active
language is selected with the ``language`` key in config.yaml.
"""
import json
from pathlib import Path

LOCALES_DIR = Path(__file__).resolve().parent / "locales"
DEFAULT_LANGUAGE = "en"


class Translator:
    def __init__(self, language: str):
        self.language = language
        self._fallback = self._load(DEFAULT_LANGUAGE)
        self._messages = self._load(language)

    @staticmethod
    def available() -> list[str]:
        return sorted(path.stem for path in LOCALES_DIR.glob("*.json"))

    def _load(self, language: str) -> dict[str, str]:
        path = LOCALES_DIR / f"{language}.json"
        if not path.is_file():
            available = ", ".join(self.available()) or "(none)"
            raise SystemExit(
                f"Unsupported language '{language}'. Available languages: {available}"
            )
        with open(path, encoding="utf-8") as f:
            return json.load(f)

    def __call__(self, key: str, **values) -> str:
        text = self._messages.get(key, self._fallback.get(key, key))
        return text.format(**values) if values else text
