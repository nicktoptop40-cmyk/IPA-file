#!/usr/bin/env python3
"""Coloca o jogo Cilla dentro da IPA do VR BOX OS.

Uso:
    python Scripts/adicionar_cilla.py VR-BOX-OS-NEON-WHITE-unsigned.ipa Cilla.ipa [saida.ipa]

Copia a pasta `full` do Cilla para `Payload/VRBoxOS.app/Cilla`. O app encontra a pasta ao abrir e mostra o jogo.
Nenhuma das duas IPAs de entrada é alterada. Assine a IPA de saída depois deste passo, nunca antes.
"""
import pathlib
import sys
import zipfile

APP = "Payload/VRBoxOS.app/"
GAME = "full/"


def copy(source, entry, target, name):
    """Copia byte a byte, mantendo data e permissões: sem o bit de execução o app não abre."""
    info = zipfile.ZipInfo(name, entry.date_time)
    info.external_attr = entry.external_attr
    info.create_system = entry.create_system
    info.compress_type = zipfile.ZIP_STORED if entry.is_dir() else zipfile.ZIP_DEFLATED
    target.writestr(info, b"" if entry.is_dir() else source.read(entry))


def main():
    if len(sys.argv) not in (3, 4):
        sys.exit(__doc__)
    app_path, game_path = map(pathlib.Path, sys.argv[1:3])
    out_path = pathlib.Path(sys.argv[3]) if len(sys.argv) == 4 else app_path.with_name("VR-BOX-OS-com-Cilla-unsigned.ipa")
    if out_path.resolve() in (app_path.resolve(), game_path.resolve()):
        sys.exit("A saída precisa ser um arquivo novo.")

    with zipfile.ZipFile(app_path) as app, zipfile.ZipFile(game_path) as game:
        names = set(app.namelist())
        if APP + "VRBoxOS" not in names:
            sys.exit(f"{app_path.name} não é uma IPA do VR BOX OS.")
        if APP + "webxr.js" not in names:
            sys.exit("Esta IPA é de uma versão anterior, sem suporte ao Cilla. Baixe a mais nova.")
        index = next((n for n in game.namelist() if n.count("/") == 3 and n.endswith(".app/" + GAME + "index.html")), None)
        if index is None:
            sys.exit(f"{game_path.name} não tem a pasta do jogo (full/index.html).")
        if b"immersive-vr" not in game.read(index):
            sys.exit("Esta versão do Cilla não tem modo VR.")
        root = index[: -len("index.html")]

        count = 0
        with zipfile.ZipFile(out_path, "w") as out:
            for entry in app.infolist():
                # Uma cópia antiga do jogo sai antes de entrar a nova.
                if not entry.filename.startswith(APP + "Cilla/"):
                    copy(app, entry, out, entry.filename)
            for entry in game.infolist():
                relative = entry.filename[len(root):]
                if entry.is_dir() or not entry.filename.startswith(root) or ".." in pathlib.PurePosixPath(relative).parts:
                    continue
                copy(game, entry, out, APP + "Cilla/" + relative)
                count += 1

    with zipfile.ZipFile(out_path) as check:
        broken = check.testzip()
        if broken:
            sys.exit(f"Arquivo corrompido na saída: {broken}")
    print(f"{out_path}: {count} arquivos do Cilla, {out_path.stat().st_size / 1e6:.0f} MB")
    if any("_CodeSignature/" in name for name in names):
        print("Atenção: a IPA de entrada já estava assinada. Assine a de saída de novo antes de instalar.")


if __name__ == "__main__":
    main()
