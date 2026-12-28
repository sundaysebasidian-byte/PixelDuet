from pathlib import Path
import hashlib,json,subprocess,sys
root,work,evid=map(Path,sys.argv[1:4])
source=json.loads((root/"source-pins.json").read_text())
expected=json.loads((root/"candidate-pins.json").read_text())
def sha(b):return hashlib.sha256(b).hexdigest()
def blob(b):return hashlib.sha1(b'blob '+str(len(b)).encode()+b'\0'+b).hexdigest()
for side in ("head","candidate"):
 folder=work/side
 actual={p.relative_to(folder).as_posix()for p in (folder/"Sources/PixelDuet").rglob("*.swift")if p.is_file()}
 assert actual==set(source) and len(actual)==21
 receipt={}
 for n in sorted(actual):
  p=folder/n;assert p.is_file()and not p.is_symlink()
  data=p.read_bytes(); pin=expected["new_git"]if side=="candidate"and n==expected["path"]else source[n]
  assert blob(data)==pin,(side,n)
  receipt[n]={"gitBlobSHA1":pin,"sha256":sha(data),"bytes":len(data)}
 out=evid/(side+"-uninstrumented-source-pins.json"); data=(json.dumps(receipt,indent=2,sort_keys=True)+"\n").encode()
 if out.exists():assert out.read_bytes()==data
 else:out.write_bytes(data)
 assert subprocess.check_output(["git","-C",str(folder),"rev-parse","HEAD"],text=True).strip()=="46b0dd7e597a9da640fedfe6a253074e420aefbe"
 print(side,len(actual),"source pins verified")
