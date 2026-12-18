#!/usr/bin/env python3
"""Configure README release links once a repository has been assigned. No upload."""
import argparse,re
from pathlib import Path
parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('repository');args=parser.parse_args()
repo=args.repository.removeprefix('https://github.com/').removesuffix('.git').rstrip('/')
if not re.fullmatch(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+',repo):parser.error('Use owner/repository or its HTTPS GitHub URL.')
root=Path(__file__).resolve().parent.parent
for name,label in [('README.md','Download the latest release'),('README.fr.md','Télécharger la dernière version')]:
 p=root/name;s=p.read_text();line=f'<!-- RELEASE_LINK -->\n[{label}](https://github.com/{repo}/releases/latest)\n<!-- /RELEASE_LINK -->'
 s,count=re.subn(r'<!-- RELEASE_LINK -->[\s\S]*?<!-- /RELEASE_LINK -->',lambda _:line,s,count=1)
 if count!=1:raise SystemExit('Release-link marker is missing in '+name)
 p.write_text(s)
print('Release links configured. No repository was created and no binary was uploaded.')
