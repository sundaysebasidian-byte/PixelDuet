"""Verify only the exact approved QA overlay is in the one fast-forward commit."""
from pathlib import Path
import hashlib,json,subprocess,sys
checkout,root,head=Path(sys.argv[1]),Path(sys.argv[2]),sys.argv[3]
prefix="Tests/PerformanceQA/solver-attribution-1228/"
workflow=".github/workflows/native-solver-attribution-1228.yml"
manifest=json.loads((root/"manifest.json").read_text())
expected={workflow,prefix+"manifest.json",*(prefix+n for n in manifest)}
rows=subprocess.check_output(["git","diff","--name-status","--no-renames",head,"HEAD"],cwd=checkout,text=True).splitlines()
actual=set()
for row in rows:
    status,n=row.split("\t")
    assert status=="A",(status,n)
    assert n not in actual
    actual.add(n)
assert actual==expected,(sorted(expected-actual),sorted(actual-expected))
modes={}
for row in subprocess.check_output(["git","ls-tree","-r","HEAD"],cwd=checkout,text=True).splitlines():
    attrs,name=row.split("\t",1)
    modes[name]=attrs.split()[0]
assert all(modes.get(name)=="100644" for name in expected),"non-regular or executable QA overlay member"
all_files={p.relative_to(root).as_posix() for p in root.rglob("*") if p.is_file()}
assert all_files==set(manifest)|{"manifest.json"}
for name,pin in manifest.items():
    assert not name.startswith("/") and ".." not in Path(name).parts
    p=root/name; assert not p.is_symlink()
    raw=p.read_bytes()
    assert len(raw)==pin["bytes"] and hashlib.sha256(raw).hexdigest()==pin["sha256"],name
print("QA overlay exact added paths:",len(expected))
