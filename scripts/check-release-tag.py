#!/usr/bin/env python3
import os,re,subprocess
from pathlib import Path
root=Path(__file__).resolve().parent.parent
version=re.search(r'^version:\s*([^+\s]+)',(root/'frontend/pubspec.yaml').read_text(),re.M).group(1)
tag=os.environ['RELEASE_TAG']
if tag!='v'+version:raise SystemExit('Release tag must match the source version.')
commit=subprocess.check_output(['git','rev-parse',f'refs/tags/{tag}^{{}}'],text=True,cwd=root).strip()
head=subprocess.check_output(['git','rev-parse','HEAD'],text=True,cwd=root).strip()
if commit!=head:raise SystemExit('Build must use the exact tagged commit.')
