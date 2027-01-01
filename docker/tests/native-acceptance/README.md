# P1.2 原生 Linux 重启验收

仅用于已安排维护窗口的 Linux amd64 测试机。脚本不发起重启。管理员只在本轮 `ready` 窗口内正常重启一次。验收使用离线镜像、测试账号、自签证书和调度探针，不申请公网证书，也不验证发布签名。

## 本地验证和打包

在仓库根目录用 PowerShell 7.3 及以上版本运行。需要 Docker Desktop、`padm-regression:local` 和本机回归使用的 xray、sing-box、nginx、ops、net 五个 Linux amd64 镜像。

```powershell
.\shell\regression\test-run-docker.ps1 -Scope reboot
.\shell\regression\run-docker.ps1 -Selector docker-reboot-test -Jobs 2
.\docker\tests\native-acceptance\pack.ps1 -OutputDirectory .\.tmp-native-acceptance
```

输出目录必须尚不存在。默认使用干净的 Git HEAD。开发时加 `-WorkspaceSnapshot`，仅以工作区的本目录文件和 `docker/tests/tun-real.sh` 覆盖 HEAD，`REVISION` 仍记录基线提交。可通过 `-ImageManifest` 指定含五项 `reference` 和 `image_id` 的回归清单，本地标签、摘要和 ID 必须匹配。TUN 会在专用 daemon 里用包内源码更新测试镜像的资源检查器。

本地回归在隔离容器里并行保留两个 daemon，验证停止后重建网络命名空间、业务探针、TUN 旧归属拒绝及清理。它同时要求整机验收入口拒绝相同 boot ID。恢复故障、定时器清理和主单元语法在容器里单独检查。

## 宿主准备

目标机需运行 systemd，使用 root、Python 3.11+、Bash、GNU tar、支持 HTTP/2 的 curl、jq、OpenSSL、iproute2、nftables、iptables、util-linux、procps 和可用的 `/dev/net/tun`。需要独占 Docker 环境、可用的 overlayfs 和私有网络命名空间。每次预检要求状态盘剩余空间超过 3 GiB，另为镜像解包和两份配置归档留足空间。

原生的 `nginx.service`、`sing-box.service`、`padm-subscription-control.service` 必须均已启用并在线。备份包含 `/etc/padm`、`/etc/nginx`、`/usr/bin/padm`、`/etc/systemd/system`、`/var/spool/cron` 和存在时的 `/etc/wireguard`。备份留在宿主的 root 私有目录，勿上传工作目录或日志。

通过受信渠道送达 `kit.tar.gz` 和 `kit.tar.gz.sha256`，核对本地记录的摘要。在包含这两个文件的目录用 root 执行。已有解包目录时先核对归属和上轮状态，禁止叠加解包。

```bash
sha256sum --strict -c kit.tar.gz.sha256 &&
mkdir -m 0700 /root/padm-native-acceptance &&
tar -xzf kit.tar.gz -C /root/padm-native-acceptance &&
(cd /root/padm-native-acceptance && sha256sum --strict --quiet -c SHA256SUMS)
```

## 验收步骤

1. 校验成功后，在业务在线时执行以下命令。`stage` 安装独立探针，沿用项目六小时日历和最多 300 秒随机延迟。等下一次本机时间 03:17、09:17、15:17 或 21:17 附近的触发，重新运行 `status` 确认 `natural` 为真。

   ```bash
   check=/root/padm-native-acceptance/src/docker/tests/native-acceptance/run.py
   python3 -I "$check" stage
   python3 -I "$check" status
   ```

2. 维护窗口开始后执行 `prepare`。它先用另一个短时定时器记录一次触发并错过一个窗口，备份原生配置，暂停三项服务，再启动隔离的 bridge 和 TUN。后台进度保存在 `/var/lib/padm-native-acceptance/report.json`。

   ```bash
   python3 -I "$check" prepare
   python3 -I "$check" status
   ```

3. 仅当最新状态为 `phase=ready` 且 `can_reboot=true` 时，由管理员在自己的终端执行一次 `sudo systemctl reboot`。等待上限为 600 秒，`deadline` 为 Unix 时间戳。超时将自动恢复原业务，**窗口结束后不要补重启**。每段验收服务运行上限为 20 分钟，停止后的清理另计。不要在验收过程中改动离线包或原业务配置。
4. 开机后自动核对 boot ID 和补跑记录，等原生业务启动并再次预检，短暂停服验证两组部署，随后恢复原业务。重新登录后用 root 运行以下命令。

   ```bash
   check=/root/padm-native-acceptance/src/docker/tests/native-acceptance/run.py
   python3 -I "$check" status
   ```

bridge 要求三个容器身份不变、启动时间更新、配置与权限一致，且站点 TLS、订阅、VLESS/WS 和流量累计正常。TUN 要求旧实例不自动启动，`up` 拒绝旧现场且证据不变。`tun_refusal` 的 `namespace` 表示旧网络归属被拒绝，`exit-status` 表示容器异常退出检查先行拒绝。脚本只在测试目录演练人工归档、重建和清理，不能据此认定产品会自动恢复 TUN。

## 报告与回收

| 阶段 | 处理 |
|---|---|
| `passed` | 自然调度、跨开机补跑、两组验收和原业务恢复均通过。 |
| `partial` | 整机流程与恢复通过，缺少六小时自然触发证据。 |
| `aborted` | 未完成验收，查看 `last_phase` 和私有日志 `work/run.log`。 |
| `restore-failed` | 查看 `errors`，核对三项原生服务、监听、网络和配置。保留 `work/native.tar`，解决冲突后重试恢复。 |

取消等待或重试恢复用 `python3 -I "$check" restore`。恢复会启动原生服务并检查配置摘要、Nginx、TCP 监听、IPv4 路由与规则、IP 转发和 nft 表名。配置漂移会保留现场，不自动覆盖文件。

确认 `restored=true`，检查并留存报告后，执行 `python3 -I "$check" cleanup` 删除本轮私有工作目录，包括备份、日志和测试镜像。报告会保留到下次 `stage`。离线包和解包目录在确认无人使用后单独回收。
