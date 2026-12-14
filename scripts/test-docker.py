#!/usr/bin/env python3
"""Docker 部署静态校验：默认 compose 必须满足最小安全边界。

不构建镜像、不启动容器、不挂载宿主设备，只解析 compose 展开结果并断言：
  - 默认 tad-module 非特权、不映射宿主端口、仅回环监听、不挂载 /sys /dev /proc
  - hardware override 才授予 privileged 与只读设备挂载
  - proxy profile 引入 Caddy 反代，且后端保持仅回环
"""
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
COMPOSE = ROOT / "docker" / "docker-compose.yml"
HARDWARE = ROOT / "docker" / "docker-compose.hardware.yml"


def compose_config(*files, profiles=()):
    cmd = ["docker", "compose"]
    for f in files:
        cmd += ["-f", str(f)]
    for p in profiles:
        cmd += ["--profile", p]
    cmd += ["config", "--format", "json"]
    out = subprocess.run(cmd, capture_output=True, text=True)
    if out.returncode != 0:
        raise AssertionError(f"compose config 失败: {out.stderr}")
    return out.stdout


def find_service(config, name):
    # 极简 JSON 解析，避免引入额外依赖：直接字符串定位，够用即可
    import json
    data = json.loads(config)
    return data["services"].get(name)


def _env_map(svc):
    env = svc.get("environment", {})
    if isinstance(env, dict):
        return env
    # list 形式 ["K=V", ...]
    return dict(e.split("=", 1) for e in env)


def check_default():
    import json
    cfg = json.loads(compose_config(COMPOSE))
    svc = cfg["services"]["tad-module"]
    # 非特权
    assert not svc.get("privileged"), "默认 tad-module 不应 privileged"
    # 不映射宿主端口
    assert "ports" not in svc, "默认 tad-module 不应映射宿主端口"
    # 仅回环监听
    env = _env_map(svc)
    addr = env.get("TAD_HTTP_ADDR", "")
    assert addr.startswith("127.0.0.1") or addr.startswith("localhost"), \
        f"默认监听地址应为回环，实际 {addr}"
    # 不挂载宿主 /sys /dev /proc
    vols = svc.get("volumes", [])
    for v in vols:
        target = v.get("target", "")
        assert target not in ("/sys", "/dev", "/proc"), \
            f"默认 tad-module 不应挂载 {target}"
    print("默认安全边界 OK：非特权、仅回环、不暴露端口、不挂载宿主设备")


def check_hardware_override():
    import json
    cfg = json.loads(compose_config(COMPOSE, HARDWARE))
    svc = cfg["services"]["tad-module"]
    assert svc.get("privileged"), "hardware override 应授予 privileged"
    targets = {v.get("target") for v in svc.get("volumes", [])}
    assert {"/sys", "/dev", "/proc"} <= targets, \
        f"hardware override 应只读挂载 /sys /dev /proc，实际 {targets}"
    for v in svc.get("volumes", []):
        if v.get("target") in ("/sys", "/dev", "/proc"):
            assert v.get("read_only"), f"{v['target']} 应为只读挂载"
    # 仍保持仅回环监听
    env = _env_map(svc)
    assert env.get("TAD_HTTP_ADDR", "").startswith("127.0.0.1"), "hardware 模式仍应仅回环"
    print("hardware override OK：显式特权 + 只读设备挂载 + 仍仅回环")


def check_proxy():
    import json
    cfg = json.loads(compose_config(COMPOSE, profiles=("proxy",)))
    assert "caddy" in cfg["services"], "proxy profile 应引入 caddy 反代"
    svc = cfg["services"]["tad-module"]
    assert not svc.get("privileged"), "proxy 模式下 tad-module 不应 privileged"
    env = _env_map(svc)
    assert env.get("TAD_HTTP_ADDR", "").startswith("127.0.0.1"), "proxy 模式下后端仍应仅回环"
    print("proxy profile OK：Caddy 反代 + 后端仅回环")


def check_truenas_variant():
    """truenas 实机版仅校验可解析，不施加安全边界断言（本就放开权限）。"""
    import json
    truenas = ROOT / "docker" / "docker-compose.truenas.yml"
    if not truenas.exists():
        print("跳过：无 docker-compose.truenas.yml")
        return
    cfg = json.loads(compose_config(truenas))
    assert "tad-module" in cfg["services"], "truenas 版应含 tad-module 服务"
    assert cfg["services"]["tad-module"].get("privileged"), "truenas 版应为特权容器"
    print("truenas 实机版 OK：可解析，privileged + 设备挂载")


if __name__ == "__main__":
    if not COMPOSE.exists():
        print("跳过：缺少 docker-compose.yml")
        sys.exit(0)
    check_default()
    check_hardware_override()
    check_proxy()
    check_truenas_variant()
    print("docker 部署静态校验全部通过")
