#!/usr/bin/env python3
"""Create a portable archive without usernames, host IDs, timestamps or xattrs."""
import argparse
import gzip
import tarfile
from pathlib import Path
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('parent',type=Path);parser.add_argument('name');parser.add_argument('destination',type=Path)
args=parser.parse_args()
if Path(args.name).name!=args.name:parser.error('Use a single archive root name.')
source=args.parent/args.name
if not source.is_dir():parser.error('Archive root is missing.')
def neutral(info):
    info.uid=info.gid=0;info.uname=info.gname='';info.mtime=0;info.pax_headers={}
    info.mode=0o755 if info.isdir() or info.mode & 0o111 else 0o644
    if info.issym() or info.islnk():
        target=Path(info.linkname)
        if target.is_absolute() or '..' in target.parts:raise ValueError('Unsafe archive link.')
    return info
with args.destination.open('xb') as stream:
    with gzip.GzipFile(filename='',fileobj=stream,mode='wb',mtime=0) as compressed:
        with tarfile.open(fileobj=compressed,mode='w') as archive:
            archive.add(source,arcname=args.name,filter=neutral)
