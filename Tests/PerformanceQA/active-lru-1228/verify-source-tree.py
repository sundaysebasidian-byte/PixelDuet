"""Confirm no CI or prior step silently changed the compiled source roster."""
from pathlib import Path
import hashlib,sys,subprocess,json
work,receipts=map(Path,sys.argv[1:3])
for side in ("base","head","candidate"):
    cwd=work/side
    subprocess.run(["git","diff","--exit-code","--","Sources/PixelDuet"],cwd=cwd,check=True,stdout=subprocess.DEVNULL)
    git_tree=subprocess.check_output(["git","write-tree"],cwd=cwd,text=True).strip()
    expected=(receipts/"candidate-tree.txt").read_text().strip() if side=="candidate" else subprocess.check_output(["git","rev-parse","HEAD^{tree}"],cwd=cwd,text=True).strip()
    assert git_tree==expected
    known=subprocess.check_output(["git","ls-files","-z","Sources/PixelDuet"],cwd=cwd).decode().split("\0")
    known={n for n in known if n.endswith(".swift")}
    actual={p.relative_to(cwd).as_posix() for p in (cwd/"Sources/PixelDuet").rglob("*.swift") if p.is_file()}
    assert actual==known and all(not (cwd/n).is_symlink() for n in actual)
    pins={n:hashlib.sha256((cwd/n).read_bytes()).hexdigest() for n in sorted(actual)}
    out=receipts/(side+"-compiled-source-pins.json")
    data=(json.dumps(pins,indent=2,sort_keys=True)+"\n").encode()
    if out.exists(): assert out.read_bytes()==data
    else: out.write_bytes(data)
    print(side,len(pins),"source pins",hashlib.sha256(data).hexdigest())
