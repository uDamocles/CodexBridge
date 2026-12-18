#!/usr/bin/env python3
import re
from pathlib import Path
root=Path(__file__).resolve().parent.parent
print(re.search(r'^version:\s*([^+\s]+)',(root/'frontend/pubspec.yaml').read_text(),re.M).group(1))
