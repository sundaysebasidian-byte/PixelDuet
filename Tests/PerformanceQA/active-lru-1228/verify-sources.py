from pathlib import Path
import sys,hashlib,subprocess
work,root=map(Path,sys.argv[1:])
base="7dd710b6a9f49dc1c242ba08450a4ef81103c83d"
head="46b0dd7e597a9da640fedfe6a253074e420aefbe"
paths={
 "PetSpriteArt.swift":"Sources/PixelDuet/Art/PetSpriteArt.swift",
 "PixelCanvas.swift":"Sources/PixelDuet/Desktop/PixelCanvas.swift",
 "PetSpritePixels.swift":"Sources/PixelDuet/Art/PetSpritePixels.swift",
 "PetOutfit.swift":"Sources/PixelDuet/Art/PetOutfit.swift",
 "DesktopApp.swift":"Sources/PixelDuet/Desktop/DesktopApp.swift",
 "DesktopStage.swift":"Sources/PixelDuet/Desktop/DesktopStage.swift",
 "DuetScene.swift":"Sources/PixelDuet/Runtime/DuetScene.swift",
 "ImageCacheProbe.swift":"Tests/Art/ImageCacheProbe.swift",
 "ci.yml":".github/workflows/ci.yml"
}
for stage in ("base","head","candidate"):
    cwd=work/stage; source=root/("exact-base" if stage=="base" else "exact-head")
    commit=subprocess.check_output(["git","rev-parse","HEAD"],cwd=cwd,text=True).strip()
    assert commit==(base if stage=="base" else head)
    for item in sorted(source.iterdir()):
        assert item.is_file()
        content=(cwd/paths[item.name]).read_bytes()
        assert content==item.read_bytes(),(stage,item.name)
        blob=hashlib.sha1(b"blob "+str(len(content)).encode()+b"\0"+content).hexdigest()
        actual=subprocess.check_output(["git","rev-parse",commit+":"+paths[item.name]],cwd=cwd,text=True).strip()
        assert actual==blob,(stage,item.name,actual,blob)
        print(stage,paths[item.name],blob,hashlib.sha256(content).hexdigest())
