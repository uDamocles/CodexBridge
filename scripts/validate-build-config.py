#!/usr/bin/env python3
"""Validate local build configuration without printing its values."""
import json
import sys


def validate(path):
    with open(path, encoding="utf-8") as source:
        values = json.load(source)
    if not isinstance(values, dict):
        raise ValueError("La configuration doit être un objet JSON.")
    names = ["API_KEY", "APP_ID", "SENDER_ID", "PROJECT_ID"]
    settings = [values.get("CODEX_BRIDGE_FIREBASE_" + name, "") for name in names]
    if any(not isinstance(value, str) for value in settings):
        raise ValueError("Les paramètres Firebase doivent être des chaînes.")
    if any(value.strip() for value in settings) and not all(value.strip() for value in settings):
        raise ValueError("Les quatre paramètres Firebase doivent être remplis ensemble.")
    if all(settings) and not settings[1].startswith("1:" + settings[2] + ":android:"):
        raise ValueError("L’identifiant Android et l’expéditeur Firebase ne correspondent pas.")


if __name__ == "__main__":
    try:
        validate(sys.argv[1])
    except (ValueError, OSError, IndexError):
        sys.exit("Configuration de build invalide : vérifiez les quatre paramètres Firebase et le format JSON.")
