# TAD6S4N 模块 · Docker 版

把 [TAD6S4N10G-fnos](https://github.com/luodaoyi/TAD6S4N10G-fnos) 打包成 Docker 镜像，运行在 TrueNAS SCALE 或任意 Linux 宿主。

## 快速开始

```bash
cd docker
docker compose up -d --build
docker compose exec tad-module cat /data/web-auth.json   # 首次查看初始密码
```

- **HTTPS 对外访问**：`docker compose --profile proxy up -d`，然后访问 `https://<主机IP>:8443/`（自签证书，浏览器提示不受信任属正常）。
- **硬件监控**（温度/SMART/GPIO）：`docker compose -f docker-compose.yml -f docker-compose.hardware.yml up -d`

## TrueNAS SCALE（25.10+）

25.10 无宿主 `docker` CLI，且内置 App 不支持 `build:`，推荐走 **Dockge**：

1. 起一个 Dockge，新建 stack，把仓库目录放进 Dockge。
2. 粘贴 `docker-compose.yml`，把 named volume `tad-data:/data` 换成宿主 dataset（如 `/mnt/tank/apps/tad-module:/data`）。
3. Deploy。

> 已有一份 TrueNAS 实机验证版 `docker-compose.truenas.yml`（特权 + 读写挂载 + 8123 对外），异地设备可直接用。

## 风扇（it87）

在 `docker/` 目录下编译并加载（内核自带 it87 不识别本板 IT8613E）：

```bash
docker compose --profile build run --rm it87-build
sudo modprobe hwmon-vid
sudo insmod ../app/it87-src/it87.ko ignore_resource_conflict=1 force_id=0x8613
```

## 配置

- 持久化 `/data`：`config.json`、`history.db`、日志、认证
- 环境变量：`TAD_USERNAME`、`TAD_PASSWORD`、`TAD_HTTP_ADDR`、`TAD_DATA_DIR`

## 说明

- 后端对非回环监听强制 Basic 认证；默认非特权，硬件能力需显式叠加 override。
- 仅支持 N100/N150/N305。
