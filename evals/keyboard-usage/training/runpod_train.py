"""Train the next-word model on a rented RunPod GPU.

Needs `runpodctl` (signed in), `ssh`, `rsync` and the key `~/.ssh/id_ed25519`.
The prepared datasets are made on this machine with `nextword_data.py` and copied
up, so the pod never needs the source downloads.

    python3 runpod_train.py start --data byu sms --init soda -- chat --init soda/last --mix "byu sms" ...

does everything up to a running training session in one command. The steps it runs:

    python3 runpod_train.py up                      # create a pod; prints its id
    python3 runpod_train.py wait POD                # prints HOST PORT once it has SSH
    python3 runpod_train.py deploy HOST PORT web soda byu ...
    python3 runpod_train.py run HOST PORT web -- web --mix web --steps 100000 --lr 0.002 --eval-steps 10000
    python3 runpod_train.py logs HOST PORT web
    python3 runpod_train.py score HOST PORT web/best
    python3 runpod_train.py pull HOST PORT web
    python3 runpod_train.py down POD                # delete the pod; it bills until then

`run` starts `nextword_train.py` with the arguments after `--` in a tmux session,
so it keeps going when the connection drops. A pod's disk goes with the pod:
`pull` the run before `down`.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shlex
import subprocess
import sys
import time
from pathlib import Path

# The same places as `nextword_model.py`, spelled out so this file needs no PyTorch.
WORK = Path(os.environ.get("BLURT_KEYBOARD_WORK", Path.home() / "blurt-keyboard-training-work"))
REPO = Path(__file__).resolve().parents[3]
SHIPPED = REPO / "App/BlurtiOS/BlurtKeyboard/NextWord"
KEY = Path("~/.ssh/id_ed25519").expanduser()
IMAGE = "runpod/pytorch:1.0.3-cu1281-torch291-ubuntu2404"
# The model is small, so any 24 GB card will do. Tried in this order, since the
# catalog lists cards that then have no capacity.
GPUS = [
    "NVIDIA GeForce RTX 4090",
    "NVIDIA RTX A5000",
    "NVIDIA GeForce RTX 3090",
    "NVIDIA L4",
    "NVIDIA RTX A6000",
]
# The pod mirrors the repository's layout, so `nextword_model.py` finds the word list.
CODE = "/workspace/blurt"
REMOTE_WORK = "/workspace/work"
TRAINING = Path(__file__).resolve().parent
PACKAGES = ["accelerate", "datasets", "numpy", "tokenizers", "transformers>=5.27"]
SESSION_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]*")


def validate_session(session: str) -> str:
    """Reject session names that could escape their remote folder or inject shell syntax."""
    if not SESSION_RE.fullmatch(session) or ".." in session:
        raise ValueError(f"invalid session name: {session!r}")
    return session


def _require_session(session: str) -> str:
    try:
        return validate_session(session)
    except ValueError as error:
        sys.exit(str(error))


def ssh_options(port: int) -> list[str]:
    return ["-i", str(KEY), "-p", str(port), "-o", "StrictHostKeyChecking=accept-new"]


def ssh(host: str, port: int, command: str, **options) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["ssh", *ssh_options(port), f"root@{host}", command], check=True, **options
    )


def rsync(port: int, sources: list[str], target: str, *flags: str) -> None:
    shell = shlex.join(["ssh", *ssh_options(port)])
    subprocess.run(["rsync", "-az", *flags, "-e", shell, *sources, target], check=True)


def pod_id(output: str) -> str | None:
    """The id in `runpodctl pod create`'s answer, or None when it made no pod."""
    if "no longer any instances" in output or '"error"' in output:
        return None
    decoder = json.JSONDecoder()
    start = 0
    while (pos := output.find("{", start)) != -1:
        try:
            decoded, end = decoder.raw_decode(output, pos)
        except ValueError:
            start = pos + 1
            continue
        if isinstance(decoded, dict) and isinstance(decoded.get("id"), str) and decoded["id"]:
            return decoded["id"]
        start = end
    return None


def endpoint(output: str) -> tuple[str, int] | None:
    """A pod's SSH address from `runpodctl ssh info`, once it has one."""
    decoder = json.JSONDecoder()
    start = 0
    while (pos := output.find("{", start)) != -1:
        try:
            found, end = decoder.raw_decode(output, pos)
        except ValueError:
            start = pos + 1
            continue
        if isinstance(found, dict) and found.get("ip") and found.get("port"):
            try:
                return (found["ip"], int(found["port"]))
            except (TypeError, ValueError):
                return None
        start = end
    return None


def run_script(session: str, arguments: list[str]) -> str:
    """The script tmux runs on the pod. Every argument is quoted once, for bash."""
    session = validate_session(session)
    log = f"{REMOTE_WORK}/{session}.log"
    return f"""#!/bin/bash
export BLURT_KEYBOARD_WORK={REMOTE_WORK}
cd {CODE}/{TRAINING.relative_to(REPO)}
python3 -u nextword_train.py {shlex.join(arguments)} 2>&1 | tee {shlex.quote(log)}
echo "finished with status ${{PIPESTATUS[0]}}" | tee -a {shlex.quote(log)}
"""


def up(args: argparse.Namespace) -> str | None:
    public = KEY.with_suffix(".pub")
    for gpu in GPUS:
        command = [
            "runpodctl", "pod", "create", "--name", args.name, "--gpu-id", gpu, "--image", IMAGE,
            "--container-disk-in-gb", str(args.disk), "--ports", "22/tcp",
            "--env", json.dumps({"SSH_PUBLIC_KEY": public.read_text().strip()}),
        ]  # fmt: skip
        if args.dry_run:
            print(shlex.join(command[:-1]), "'{\"SSH_PUBLIC_KEY\": ...}'")
            return None
        made = subprocess.run(command, capture_output=True, text=True, timeout=300)
        if found := pod_id(made.stdout):
            print(found)
            print(f"next: wait {found}; when finished: down {found}", file=sys.stderr)
            return found
        combined = made.stdout + made.stderr
        if made.returncode == 0 and "no longer any instances" not in combined:
            sys.exit(
                f"{gpu}: pod create exited 0 without a parseable pod id; check active pods\n"
                f"stdout: {made.stdout}\nstderr: {made.stderr}"
            )
        print(f"{gpu}: no capacity", file=sys.stderr)
    sys.exit("every GPU type was out of capacity; try again shortly")


def wait(args: argparse.Namespace) -> tuple[str, int]:
    deadline = time.monotonic() + args.timeout
    while time.monotonic() < deadline:
        got = subprocess.run(["runpodctl", "ssh", "info", args.pod], capture_output=True, text=True)
        if found := endpoint(got.stdout):
            print(*found)
            return found
        time.sleep(15)
    sys.exit(f"pod {args.pod} exposed no SSH address within {args.timeout} s")


def deploy(args: argparse.Namespace) -> None:
    missing = [name for name in args.data if not (WORK / "data" / name).is_dir()]
    if missing:
        sys.exit(f"not prepared in {WORK / 'data'}: {' '.join(missing)}")
    remote = f"root@{args.host}"
    words = SHIPPED.relative_to(REPO)
    ssh(
        args.host,
        args.port,
        "apt-get update -qq; apt-get install -y -qq tmux rsync && "
        f"mkdir -p {CODE}/{TRAINING.relative_to(REPO)} {CODE}/{words} {REMOTE_WORK}/data {REMOTE_WORK}/scratch {REMOTE_WORK}/runs && "
        f"pip install --quiet --root-user-action=ignore --break-system-packages {shlex.join(PACKAGES)}",
    )
    scripts = [
        str(path) for pattern in ("nextword_*.py", "piece_*.py") for path in TRAINING.glob(pattern)
    ]
    rsync(args.port, scripts, f"{remote}:{CODE}/{TRAINING.relative_to(REPO)}/")
    rsync(args.port, [str(SHIPPED / "words.txt")], f"{remote}:{CODE}/{words}/")
    rsync(args.port, [str(WORK / "scratch") + "/"], f"{remote}:{REMOTE_WORK}/scratch/")
    for name in args.data:
        rsync(args.port, [str(WORK / "data" / name)], f"{remote}:{REMOTE_WORK}/data/")
    for name in args.init:
        # macOS ships openrsync, which cannot create the missing parent itself.
        ssh(args.host, args.port, f"mkdir -p {REMOTE_WORK}/runs/{shlex.quote(name)}")
        rsync(
            args.port, [str(WORK / "runs" / name / "last")], f"{remote}:{REMOTE_WORK}/runs/{name}/"
        )
    ssh(args.host, args.port, "python3 -c 'import torch; print(torch.cuda.get_device_name(0))'")


def run(args: argparse.Namespace) -> None:
    session = _require_session(args.session)
    quoted_session = shlex.quote(session)
    path = f"/tmp/{session}.sh"
    quoted_path = shlex.quote(path)
    ssh(args.host, args.port, f"tmux kill-session -t {quoted_session} 2>/dev/null; true")
    ssh(
        args.host,
        args.port,
        f"cat > {quoted_path} && chmod 700 {quoted_path}",
        input=run_script(session, args.arguments),
        text=True,
    )
    ssh(args.host, args.port, f"tmux new-session -d -s {quoted_session} {quoted_path}")
    print(f"started; follow it with: logs {args.host} {args.port} {session}")


def logs(args: argparse.Namespace) -> None:
    session = _require_session(args.session)
    log = shlex.quote(f"{REMOTE_WORK}/{session}.log")
    # A progress bar rewrites one line; show each rewrite's last state.
    ssh(args.host, args.port, f"tr '\\r' '\\n' < {log} | grep -v '^$' | tail -n {args.lines}")


def score(args: argparse.Namespace) -> None:
    """Score runs that are on the pod against a held-out file, on its GPU."""
    command = shlex.join(["python3", "nextword_score.py", *args.runs, "--lines", args.lines])
    folder = f"{CODE}/{TRAINING.relative_to(REPO)}"
    ssh(
        args.host,
        args.port,
        f"cd {folder} && BLURT_KEYBOARD_WORK={REMOTE_WORK} {command} 2>/dev/null",
    )


def pull(args: argparse.Namespace) -> None:
    for name in args.runs:
        (WORK / "runs" / name).mkdir(parents=True, exist_ok=True)
        rsync(
            args.port,
            [
                f"root@{args.host}:{REMOTE_WORK}/runs/{name}/best",
                f"root@{args.host}:{REMOTE_WORK}/runs/{name}/last",
            ],
            str(WORK / "runs" / name) + "/",
        )


def start(args: argparse.Namespace) -> None:
    """Everything at once: create a pod, wait for it, copy up, and start training."""
    # The run's folder name, the first training argument, also names the session and log.
    args.session = _require_session(args.arguments[0])
    args.pod = up(args)
    if args.pod is None:
        return
    args.host, args.port = wait(args)
    # The address is assigned a little before the pod's SSH server answers.
    for _ in range(20):
        if (
            subprocess.run(["ssh", *ssh_options(args.port), f"root@{args.host}", "true"]).returncode
            == 0
        ):
            break
        time.sleep(15)
    deploy(args)
    run(args)
    print(f"pod {args.pod} bills until: down {args.pod}")


def down(args: argparse.Namespace) -> None:
    subprocess.run(["runpodctl", "pod", "delete", args.pod], check=True)


def parser() -> argparse.ArgumentParser:
    top = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    commands = top.add_subparsers(required=True)

    def command(function, *, pod=False, address=False):
        made = commands.add_parser(function.__name__, help=(function.__doc__ or "").strip() or None)
        made.set_defaults(function=function)
        if pod:
            made.add_argument("pod", help="pod id printed by `up`")
        if address:
            made.add_argument("host")
            made.add_argument("port", type=int)
        return made

    made = command(up)
    made.add_argument("--name", default="blurt-next-word")
    made.add_argument("--disk", type=int, default=40, help="container disk, in GB")
    made.add_argument("--dry-run", action="store_true", help="print the command and create nothing")
    command(wait, pod=True).add_argument("--timeout", type=int, default=900)
    made = command(deploy, address=True)
    made.add_argument("data", nargs="*", help="prepared sources to copy up, e.g. web soda byu")
    made.add_argument(
        "--init", action="append", default=[], help="a local run whose `last` to copy up"
    )
    made = command(run, address=True)
    made.add_argument("session", help="tmux session and log name")
    made.add_argument("arguments", nargs="+", help="arguments for nextword_train.py, after `--`")
    made = command(logs, address=True)
    made.add_argument("session")
    made.add_argument("--lines", type=int, default=30)
    made = command(score, address=True)
    made.add_argument("runs", nargs="+", help="run folders on the pod, e.g. chat/best")
    made.add_argument("--lines", default="test", choices=["test", "validation"])
    command(pull, address=True).add_argument("runs", nargs="+", help="run folders to copy back")
    made = command(start)
    made.add_argument("arguments", nargs="+", help="arguments for nextword_train.py, after `--`")
    made.add_argument("--data", nargs="*", default=[], help="prepared sources to copy up")
    made.add_argument(
        "--init", action="append", default=[], help="a local run whose `last` to copy up"
    )
    made.add_argument("--name", default="blurt-next-word")
    made.add_argument("--disk", type=int, default=40, help="container disk, in GB")
    made.add_argument("--timeout", type=int, default=900)
    made.set_defaults(dry_run=False)
    command(down, pod=True)
    return top


if __name__ == "__main__":
    chosen = parser().parse_args()
    chosen.function(chosen)
