"""子进程执行与进程组清理、JSON 行事件输出、SHA-256 哈希与目录 fsync 工具。"""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import signal
import subprocess

from config import ReleaseError


class Cancelled(Exception):
    """收到中断信号（SIGINT/SIGTERM）时抛出的任务取消异常。"""
    pass


def emit(kind: str, message: str = "", **values) -> None:
    """向 stdout 输出单行 JSON 结构化事件并立即刷新，供调用方实时消费。"""
    print(json.dumps(dict(type=kind, message=message, **values), ensure_ascii=False), flush=True)


def cancelled(signum, frame):
    """将 SIGINT/SIGTERM 信号转换为 `Cancelled` 异常，触发构建流程的清理逻辑。"""
    raise Cancelled("构建已取消")


def stop_process_group(process: subprocess.Popen) -> None:
    """干净终止整个子进程组：先发 SIGTERM 并等待最多 5 秒，超时后以 SIGKILL 兜底并回收进程。"""
    try:
        os.killpg(process.pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        pass
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    process.wait()


def run(command, cwd=None, capture: bool = False, env: dict | None = None) -> str:
    """在独立会话中执行子进程；异常或取消时自动终止整个子进程组。

    `capture=True` 时缓冲并返回合并后的标准输出/错误（失败时截断保留末尾 3000 字符）；
    `capture=False` 时逐行通过 `emit("log", ...)` 实时转发日志。
    """
    environment = dict(os.environ)
    if env:
        environment.update(env)
    process = subprocess.Popen(
        [str(v) for v in command],
        cwd=cwd,
        env=environment,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
        start_new_session=True,
    )
    lines = []
    try:
        assert process.stdout is not None
        for line in process.stdout:
            if capture:
                lines.append(line)
            else:
                emit("log", line.rstrip())
        code = process.wait()
        if code:
            detail = "".join(lines)[-3000:] if capture else "请查看上方日志。"
            raise ReleaseError(f"{Path(command[0]).name} 失败（退出码 {code}）：{detail}")
        return "".join(lines)
    except BaseException:
        stop_process_group(process)
        raise
    finally:
        if process.stdout is not None:
            process.stdout.close()


def sha256_file(path: Path) -> str:
    """以 1 MiB 分块流式计算文件的 SHA-256 十六进制摘要。"""
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def sync_directory(path: Path) -> None:
    """对目录描述符执行 `fsync`，确保目录项原子重命名持久化到磁盘。"""
    descriptor = os.open(path, os.O_RDONLY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)
