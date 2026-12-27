import shlex

import pytest

import runpod_train as pod


def test_pod_id_reads_the_created_pod_and_rejects_refusals():
    assert pod.pod_id('creating...\n{"id": "abc123", "name": "x"}') == "abc123"
    assert pod.pod_id('{"id": "abc123", "name": "x"}\nwarning: update available') == "abc123"
    assert pod.pod_id('notice {ok}\n{"id": "abc123"}') == "abc123"
    assert pod.pod_id("There are no longer any instances available") is None
    assert pod.pod_id('{"error": "bad gpu"}') is None
    assert pod.pod_id("not json at all") is None
    assert pod.pod_id('{"name": "no id"}') is None
    assert pod.pod_id('{"id": ""}') is None
    assert pod.pod_id('{"notice": {"id": "nested"}}') is None
    assert pod.pod_id('{"notice": {"id": "nested"}}\n{"id": "abc123"}') == "abc123"


def test_up_parses_stdout_separately_from_stderr_warnings(monkeypatch, tmp_path):
    key = tmp_path / "id_ed25519"
    key.with_suffix(".pub").write_text("ssh-ed25519 AAAA test\n", encoding="utf-8")
    monkeypatch.setattr(pod, "KEY", key)
    done = type(
        "Done",
        (),
        {
            "returncode": 0,
            "stdout": '{"id": "pod-ok"}\n',
            "stderr": 'warning: {"error": "ignored stderr notice"}\n',
        },
    )()
    monkeypatch.setattr("subprocess.run", lambda *_a, **_k: done)
    assert pod.up(pod.parser().parse_args(["up"])) == "pod-ok"


def test_up_stops_instead_of_retrying_when_create_exits_zero_without_id(monkeypatch, tmp_path):
    key = tmp_path / "id_ed25519"
    key.with_suffix(".pub").write_text("ssh-ed25519 AAAA test\n", encoding="utf-8")
    monkeypatch.setattr(pod, "KEY", key)
    attempts = 0

    def fake_run(*_a, **_k):
        nonlocal attempts
        attempts += 1
        return type("Done", (), {"returncode": 0, "stdout": "created ok\n", "stderr": ""})()

    monkeypatch.setattr("subprocess.run", fake_run)
    with pytest.raises(SystemExit, match="without a parseable pod id"):
        pod.up(pod.parser().parse_args(["up"]))
    assert attempts == 1


def test_endpoint_waits_for_both_address_and_port():
    assert pod.endpoint('{"ip": "1.2.3.4", "port": 2222}') == ("1.2.3.4", 2222)
    assert pod.endpoint('{"ip": "1.2.3.4", "port": 2222}\nwarning: update available') == (
        "1.2.3.4",
        2222,
    )
    assert pod.endpoint('notice {ok}\n{"ip": "1.2.3.4", "port": 2222}') == ("1.2.3.4", 2222)
    assert pod.endpoint('{"ip": "1.2.3.4", "port": "bad"}') is None
    assert pod.endpoint('{"ip": "1.2.3.4"}') is None
    assert pod.endpoint('{"error": "pod not ready"}') is None
    assert pod.endpoint("") is None


def test_run_script_quotes_each_argument_once():
    mix = "byu byu persona; rm -rf /"
    script = pod.run_script("chat", ["chat", "--mix", mix, "--steps", "8000"])
    line = next(row for row in script.splitlines() if "nextword_train.py" in row)
    arguments = shlex.split(line.split(" 2>&1")[0])
    assert arguments[3:] == ["chat", "--mix", mix, "--steps", "8000"]
    assert "BLURT_KEYBOARD_WORK=/workspace/work" in script
    assert "evals/keyboard-usage/training" in script


def test_parser_takes_training_arguments_after_a_separator():
    chosen = pod.parser().parse_args(
        ["run", "1.2.3.4", "2222", "web", "--", "web", "--mix", "web", "--steps", "10"]
    )
    assert (chosen.host, chosen.port, chosen.session) == ("1.2.3.4", 2222, "web")
    assert chosen.arguments == ["web", "--mix", "web", "--steps", "10"]
    assert chosen.function is pod.run


def test_up_dry_run_prints_the_command_and_creates_nothing(capsys, monkeypatch, tmp_path):
    key = tmp_path / "id_ed25519"
    key.with_suffix(".pub").write_text("ssh-ed25519 AAAA test\n")
    monkeypatch.setattr(pod, "KEY", key)
    monkeypatch.setattr("subprocess.run", lambda *_a, **_k: pytest.fail("ran a command"))
    pod.up(pod.parser().parse_args(["up", "--dry-run"]))
    printed = capsys.readouterr().out
    assert "runpodctl pod create" in printed and pod.GPUS[0] in printed
    assert "AAAA" not in printed


def test_start_runs_every_step_in_order_with_the_new_pod(monkeypatch):
    calls: list[object] = []

    def up(_args):
        calls.append("up")
        return "pod1"

    def wait(args):
        calls.append(("wait", args.pod))
        return "1.2.3.4", 22

    # Built first: the parser names each command after its function.
    parser = pod.parser()
    monkeypatch.setattr(pod, "up", up)
    monkeypatch.setattr(pod, "wait", wait)
    monkeypatch.setattr(pod, "deploy", lambda a: calls.append(("deploy", a.host, a.data, a.init)))
    monkeypatch.setattr(pod, "run", lambda a: calls.append(("run", a.session, a.arguments)))
    monkeypatch.setattr("subprocess.run", lambda *_a, **_k: type("Done", (), {"returncode": 0})())
    chosen = parser.parse_args(
        ["start", "--data", "byu", "sms", "--init", "soda", "--", "chat", "--steps", "5"]
    )
    chosen.function(chosen)
    assert calls == [
        "up",
        ("wait", "pod1"),
        ("deploy", "1.2.3.4", ["byu", "sms"], ["soda"]),
        ("run", "chat", ["chat", "--steps", "5"]),
    ]


@pytest.mark.parametrize("name", ["web", "chat-2", "v1.0_alpha", "a"])
def test_validate_session_accepts_safe_names(name):
    assert pod.validate_session(name) == name


@pytest.mark.parametrize(
    "name",
    [
        "",
        "../escape",
        "dir/name",
        "a..b",
        ".hidden",
        "-flag",
        "chat; id",
        "$(id)",
        "web\n",
        "web name",
    ],
)
def test_validate_session_rejects_unsafe_names(name):
    with pytest.raises(ValueError, match="invalid session name"):
        pod.validate_session(name)


def test_run_rejects_unsafe_session_before_ssh(monkeypatch):
    monkeypatch.setattr(pod, "ssh", lambda *_a, **_k: pytest.fail("ran ssh"))
    chosen = pod.parser().parse_args(["run", "1.2.3.4", "22", "bad;id", "--", "chat"])
    with pytest.raises(SystemExit, match="invalid session name"):
        pod.run(chosen)


def test_run_quotes_remote_script_path(monkeypatch):
    commands: list[str] = []

    def fake_ssh(_host, _port, command, **_options):
        commands.append(command)

    monkeypatch.setattr(pod, "ssh", fake_ssh)
    chosen = pod.parser().parse_args(["run", "1.2.3.4", "22", "chat-1", "--", "chat"])
    pod.run(chosen)
    assert commands == [
        "tmux kill-session -t chat-1 2>/dev/null; true",
        "cat > /tmp/chat-1.sh && chmod 700 /tmp/chat-1.sh",
        "tmux new-session -d -s chat-1 /tmp/chat-1.sh",
    ]


def test_logs_rejects_unsafe_session_before_ssh(monkeypatch):
    monkeypatch.setattr(pod, "ssh", lambda *_a, **_k: pytest.fail("ran ssh"))
    chosen = pod.parser().parse_args(["logs", "1.2.3.4", "22", "../secret"])
    with pytest.raises(SystemExit, match="invalid session name"):
        pod.logs(chosen)


def test_start_rejects_unsafe_session_before_provisioning(monkeypatch):
    monkeypatch.setattr(pod, "up", lambda *_a, **_k: pytest.fail("provisioned a pod"))
    chosen = pod.parser().parse_args(["start", "--", "chat;id", "--steps", "5"])
    with pytest.raises(SystemExit, match="invalid session name"):
        pod.start(chosen)
