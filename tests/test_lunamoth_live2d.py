"""Live2D models: catalog, download (mocked network), import, serving, choosing."""

import json

import httpx
import pytest
from starlette.testclient import TestClient

from lunamoth import live2d
from lunamoth.app import create, resolve_model
from lunamoth.cli import main
from lunamoth.config import Settings

MODEL3 = {
    "Version": 3,
    "FileReferences": {
        "Moc": "M.moc3",
        "Textures": ["M.2048/texture_00.png"],
        "Physics": "M.physics3.json",
        "Expressions": [{"Name": "a", "File": "exp/a.exp3.json"}],
        "Motions": {"Idle": [{"File": "motions/idle.motion3.json"}], "Tap": [{"File": "motions/idle.motion3.json"}]},
    },
}


def fake_net(requests: list):
    def handle(req: httpx.Request) -> httpx.Response:
        requests.append(str(req.url))
        if str(req.url) == live2d.CORE_URL:
            return httpx.Response(200, content=b"var Live2DCubismCore;" + b" " * 20000)
        if req.url.path.endswith(".model3.json"):
            return httpx.Response(200, json=MODEL3)
        return httpx.Response(200, content=b"x")

    return httpx.Client(transport=httpx.MockTransport(handle))


def test_catalog_default_is_hiyori_from_the_pinned_samples():
    assert live2d.DEFAULT == "hiyori" and live2d.BY_ID["hiyori"].source == "Hiyori"
    assert live2d.SAMPLES_COMMIT in live2d.SAMPLES_URL
    assert len({s.id for s in live2d.CATALOG}) == len(live2d.CATALOG)


def test_referenced_files_dedupes_and_refuses_escapes():
    files = live2d.referenced_files(MODEL3)
    assert files == [
        "M.moc3",
        "M.physics3.json",
        "M.2048/texture_00.png",
        "exp/a.exp3.json",
        "motions/idle.motion3.json",
    ]
    for bad in ("../x.png", "/etc/passwd"):
        with pytest.raises(ValueError):
            live2d.referenced_files({"FileReferences": {"Moc": bad}})


def test_download_installs_core_and_model(tmp_path):
    seen: list = []
    path = live2d.download("hiyori", tmp_path, client=fake_net(seen))
    assert path == tmp_path / "live2d-models" / "hiyori" / "Hiyori.model3.json"
    assert (tmp_path / "live2d-models" / "hiyori" / "motions" / "idle.motion3.json").is_file()
    assert live2d.core_path(tmp_path).is_file()
    assert all(u.startswith(live2d.SAMPLES_URL) for u in seen if u != live2d.CORE_URL)
    info = live2d.model_info("hiyori", tmp_path)
    assert info["url"] == "/models/hiyori/Hiyori.model3.json"
    rows = {r["id"]: r for r in live2d.listing(tmp_path)}
    assert rows["hiyori"]["installed"] and not rows["haru"]["installed"]
    # no half-finished folders left behind
    assert [p.name for p in (tmp_path / "live2d-models").iterdir()] == ["hiyori"]


def test_failed_download_leaves_nothing(tmp_path):
    def handle(req):
        if req.url.path.endswith(".moc3"):
            return httpx.Response(404)
        return (
            httpx.Response(200, json=MODEL3)
            if req.url.path.endswith(".model3.json")
            else httpx.Response(200, content=b"Live2DCubismCore" + b" " * 20000)
        )

    with pytest.raises(httpx.HTTPStatusError):
        live2d.download("mao", tmp_path, client=httpx.Client(transport=httpx.MockTransport(handle)))
    assert live2d.installed(tmp_path) == {}
    assert list((tmp_path / "live2d-models").iterdir()) == []


def test_import_and_remove(tmp_path):
    src = tmp_path / "My Model"
    (src / "runtime").mkdir(parents=True)
    (src / "runtime" / "my.model3.json").write_text(json.dumps(MODEL3), encoding="utf-8")
    home = tmp_path / "home"
    mid = live2d.import_model(src, base=home)
    assert mid == "my-model"
    assert live2d.model_info(mid, home)["url"] == "/models/my-model/my.model3.json"
    assert {r["id"]: r for r in live2d.listing(home)}[mid]["note"] == "Imported"
    with pytest.raises(FileExistsError):
        live2d.import_model(src, base=home)
    live2d.remove(mid, home)
    assert live2d.installed(home) == {}
    with pytest.raises(ValueError):
        live2d.import_model(tmp_path / "nothing-here", base=home)


def test_cli_json_lines(tmp_path, capsys):
    assert main(["live2d", "list", "--json", "--home", str(tmp_path)]) == 0
    rows = json.loads(capsys.readouterr().out)
    assert rows[0]["id"] == "hiyori" and rows[0]["default"]
    assert main(["live2d", "remove", "nope", "--json", "--home", str(tmp_path)]) == 1
    assert json.loads(capsys.readouterr().out.strip())["event"] == "error"


def test_server_serves_the_chosen_model_and_core(tmp_path):
    live2d.download("hiyori", tmp_path, client=fake_net([]))
    settings = Settings(home=tmp_path, live2d_model="hiyori", tts="silent")
    assert resolve_model(settings)["url"] == "/models/hiyori/Hiyori.model3.json"
    # a model that is not installed falls back to one that is
    assert resolve_model(Settings(home=tmp_path, live2d_model="natori"))["name"] == "hiyori"
    assert resolve_model(Settings(home=tmp_path / "empty", live2d_model="natori")) == {}
    app, _ = create(settings)
    with TestClient(app) as c:
        assert c.get("/models/hiyori/Hiyori.model3.json").json()["Version"] == 3
        assert c.get("/libs/live2dcubismcore.min.js").status_code == 200
        with c.websocket_connect("/v1/pet") as pet:
            assert pet.receive_json()["model"]["url"] == "/models/hiyori/Hiyori.model3.json"
