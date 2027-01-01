# Docker 版功能对照表

修订日期：2026-11-17

这份表是“原生菜单功能”和“Docker 当前能力”的第一阶段基线。状态只表示
Docker 现在能否通过受管控制命令完成对应能力，不表示底层镜像里是否包含某个
上游程序。

当前导航（2026-10-19）：Docker 首页已按原生版归为安装与重装、订阅与用户、
协议与入口、站点与证书、路由与访问控制、核心与服务、系统与脚本、
高级与危险操作 8 类，并复用共享菜单样式。当前路径见 [Docker 菜单导航](docker-guide.md#安装)。
下文历史记录的顶层 `9` 协议、`17` 路由和 `18` 维护，分别对应
`3 → 8`、`5 → 1 → 8` 和 `7 → 1`。菜单按可见操作连续编号。
SOCKS5 入站保留不可用说明；两版核心升级机制保持原样，Docker 继续整包验签升级与回滚。
共享样式也覆盖首次配置、TLS 管理和配置编辑的标题、列表及摘要边框；
输入顺序、默认值、凭据隐藏、确认与事务和非交互 `--preview` 输出保持。
本表支持状态和历史验收结论不变。

后续实施顺序和验收门槛见
[Docker 菜单与功能对齐实施计划](docker-menu-parity-plan.md)。计划安排不改变本表的当前支持状态。

2026-11-04 对账保留 `feature_matrix` 的 36 项状态，其中 14 项仍为 `deferred`；
它们包含已交付子能力的环境门槛、固定核心反例和汇总项，并非 14 项待开发功能。
本机代码项随 6A.23 收口，16 个公开协议管理按 3D.26 已为 `supported`。
逐项证据、未决条件、明确限制与重复归属见
[14 项 deferred 对账](docker-deferred-status-2026-11-04.md)。
当前收口不再单独以 ARM64 架构为门槛；未实测结果、独立功能门槛和支持状态保持。
下文按日期保留的早期“未验/未交付”结论不覆盖后续正式证据；当前结论以该对账、
本表现状行及[原生验收记录](docker-native-acceptance-2026-10-18.md)为准。

2026-11-16 正式 `3.43.7` 的可信发布已验；B `.7` 控制入口从原 `.4` 归档完成
预览自动清场、外部续期隔离、正式恢复及单次整机重启，业务与五镜像保持原 `.4`。
固定 Debian 13/amd64/bridge/IPv4/Xray WS 443 公网正反例经 A 临时 SSH TCP 转发
通过，不计 Windows 直连或原生 URI 导入；A 仍为 `.4`，业务、材料、调度与 DNS 未改。
证据见实施计划 6A.29–6A.32；自然续期、arm64/IPv6、其它核心/协议、控制角色和
WG/多 Peer 新机恢复及长稳仍待验，16 supported/14 deferred 不变。

同日 6A.35 已完成 A/B 固定 Debian 13/amd64/IPv4 单 Peer 的正式 WireGuard
准备、配对、首次启用、停启及停启前后真实加密传输；两端已恢复原无 WG 规格，
规范密钥经精确手工删除，业务、账目及 B 隔离保持，不是 CLI 自带 reset。
这项证据不覆盖控制同步、多 Peer、迁移、WG 灾备、启用态重启、arm64/IPv6 或长稳。
6A.36 只读核实两端显式账号均为 0、历史账目各 19 条；原生控制同步尚未执行，
角色退出及完整恢复成本见实施计划，不把历史账目数当作账号碰撞。
6A.37 补齐本机隔离双 Engine 的 purge、原无角色归档恢复及最新业务合并复演，
核对累计、身份、最新额度、受管控制材料和 cron 清场；不代替生产角色撤回或 systemd 验收。

6A.38–6A.39 随后以真实验签的正式 `.7`，在本地可销毁 Debian 13 amd64 的完整
独立内核/systemd/Engine 双 QEMU guest 上完成单 Peer 账号自主增删，以及控制角色/WG
启用态双 guest 真实重启。原 7 个容器自然恢复、两 boot 双向加密、六组严格 TLS
正反例、重启后自主删除和全量下载增量通过，最终正常关机；原中断轮次保留，
1029 份原件断网绑定。隔离原点别名不等于公网；arm64/IPv6、公网多机、迁移、
多 Peer 重启、角色/WG 新机灾备及长稳仍待验，完整网络管理状态不升级。

2026-11-17，6A.46 另补正式 `.7` 本地完整独立内核双机的单 Peer 新机角色/WG 恢复：
隔离旧源后在新 machine/SSH/Engine 身份的空目标正式 preview/apply，
主控换身份、撤权/rebind，原日历自主 `0 → 1` 及严格 TLS/完整正文计量通过。
双机正常关机、父盘摘要保持；恢复联网拉镜像，事后断网独验绑定 3002 份原件。
仅关闭固定 amd64/IPv4/单 Peer 子项，公网多机、多 Peer、arm64/IPv6、其它核心、
信号/断电、控制面防护及长稳仍待验，16 supported/14 deferred 不变。

后续 [6A.71–6A.73](docker-menu-parity-plan.md#6a71-正式本地三节点控制验收与-icmp-首配阻塞)
已补正式 `.44` 固定本地 amd64/IPv4 一主两被控的自主同步、三机重启、
单 Peer 撤权、双 Peer 空白主控灾备及该灾备组合的整机重启。
表中多 Peer 重启与灾备待验范围不再包括这些固定组合；
不外推公网、arm64/IPv6、其它拓扑、断电或长稳。

同日 6A.47 单次正式控制防护 enable 返回 rc 14，当前 nonce 完整 Peer CLI rc 0，
无 source-verified；原启用失败保持。随后从失败盘新 child 断网审计恢复通过：
规格/文件/WG/额度保持、累计不降、规则与临时材料清场，严格 TLS 业务及计量通过。
唯一原 nonce 回执在原窗口内，具体拒绝分支未证，不沿用旧失败归因。
首轮审计遇锁断言失败保留；只改有界只读清场观察，未重复 enable 或放宽 30 秒门禁。
断网独验绑定 1994 份原件，恢复审计通过，防护与具体拒绝分支均未证；
16 supported/14 deferred 不变，未连接或重启 A/B。

6A.49 新跟踪轮另证 21 次 pending、原 30 秒相对门槛返回 HOST 10，
外层恢复后 enable 14；未进入 verified 后快照或 Commit，不追认 6A.47 同因。
驱动事后容器 ID 比较失败保留，独验只确认静态恢复与正常关机，不计防护通过。

2026-10-18 已补 Debian 13 原生 amd64 的正式发布验签、WS 21 首配、
升级/回滚、整机重启、公网客户端和 Cloudflare CDN 正反例，以及
Let's Encrypt standalone 签发、真实续期调度和 WS/SSH 精确封禁。
SSH 项依赖测试目录权限修正，正式版本缺陷及尚未发布的源码修复见
[本轮原生验收记录](docker-native-acceptance-2026-10-18.md)。
Redirect 另有 IPv4 TCP/TLS 与实际规则计数证据；TProxy 出现广播误捕获和内存/Swap
耗尽后，已通过 SSH 恢复及重启验证。完整循环机制尚未实测；精确撤销后规格已清除
透明宿主集成，业务保持停止且 `restart=no`；TProxy/TUN 及完整卸载仍待补验，
远端原生测试目录已清理。
当前源码还禁止 TProxy/Redirect 规则容器自动重启，旧编排仅兼容受管停止、清理与更新；
更新及旧备份恢复规范化该策略，普通启动先拒绝旧策略。此修复尚未发布，不改变支持状态。
透明集成启用时仅允许具备受管重启 marker 的当前及目标控制包；旧包须先停用集成再切换版本。
证据只覆盖记录中的组合；原生 arm64、实际到期续期和其余验收缺口继续保留，
不据单一工作流通过升级完整管理或灾备状态。

2026-10-24 正式 `3.41.5` 的原生站点/ALPN 13 阶段已补齐限定证据：
Debian 13 amd64、普通 bridge、公网 IPv4 TCP、固定 Mihomo `v1.19.28`，
覆盖 `27/29` 三种顺序、主/组订阅、三主题及特殊站名、302 与恢复。
57 正例、35 拒绝、88 项 ALPN 和资源正文由独立核验器复核，测试资源已精确清理。
此前两轮 UDP 整轮未过；第二轮 TUIC 正例超时后剩余四例未执行，后续定向补验见下。
固定客户端的 HTTPUpgrade 原生 URI 导入也未通过，手工对照不代替原生导入。
各项原始失败与环境边界见[原生验收记录](docker-native-acceptance-2026-10-18.md)，
完整协议管理及整体计划继续 `deferred`。

同日正式 `3.41.6` 经固定新旧三件套与生产 Cosign 验签、正式 `update` 升级；
独立断网核验确认前后 WS 2 正/2 拒绝、原 URI、业务字节/权限、timer 和累计保持，
仅 release/images 改变，正式回滚点 `update.SR95Tw` 保留。
本轮可信包已包含分享组合法未排序列表修复，证据不替代其余环境验收。

正式 `3.41.6` 的 TLS 四阶段实际独验通过：原生 13 正/8 拒绝，HTTPUpgrade
手工对照 6 正/3 拒绝，4 次主/组下载及 4 次错 token 拒绝，七入口未排序
分享组已验证。协议 23 原生 URI 导入的既有失败不因此关闭。固定 Mihomo 的源码及
同 binary 三个断网假身份对照已定位：导入保留 `network=httpupgrade`，发送端
仅 `network=ws` 进入升级分支，前者实际发出普通 TLS 内的非 HTTP 首包。
正式 URI 不变，手工对照不算原生成功，整体仍 `deferred`。

2026-10-25 同包另完成固定 Xray `26.3.27/d2758a0` 的七入口显式转换互通：
原 WS、七入口共存、纯 sing-box 23、恢复 WS 四阶段共 19 正/11 错认证拒绝，
另有主组 4 次严格 HTTPS 下载/4 次错 token 404、2 次组业务和 11 次错 SNI 拒绝。
正例由实际下载的正式 URI 转换配置，只有连接地址/端口映射；四档及 4 项实物
篡改负控独验通过，恢复和精确清理完成。转换器已接 VMess 定向和日常合同，
7 模板/14 负控及 Docker 定向入口 `227.036` 秒通过。
本证据不属于原生 URI 导入，不能据此关闭 Mihomo HTTPUpgrade 限制，
也不扩大 UDP、重启、其它客户端或环境支持；透明继续关闭。

同包路由原 WS 与 15 业务阶段独验取得 50 正/31 拒绝，覆盖两核心选择性/全局
SOCKS5 TCP、纯 sing-box 解析后阻断及认证拒绝/上游不可用/恢复。
收尾因 Docker veth 的三条 link-local 地址替换而断言失败，原整轮继续失败；
稳定宿主地址、原材料/权限/timer 恢复及独立 WS 1 正/1 拒绝、网站 TLS/200
另验通过，四份认领备份和唯一远端目录已精确清理。UDP、IPv6、WARP、
系统解析器回退陷阱、纯 sing-box 阶段网站/订阅及重启不由本轮证明。

后续同包纯 sing-box 路由与发布共存的五阶段补验独核通过：8 正/7 拒绝，
含 HTTPUpgrade 手工 1 正/1 拒绝；6 原点 nonce 各一次、5 拒绝零到达。
主订阅精确 3 URI、独立账号分享组精确 1 URI，2 下载/2 错 token 拒绝，
五份网站正文与运行中 Nginx 的 inline return 原件相等。同一 pure 部署完成
认证拒绝/恢复，原 WS、材料权限及调度恢复后精确清理。该新证据补齐 pure
网站/订阅共存，不改旧整轮失败，也不证明系统解析器回退或原生 HTTPUpgrade 导入。

系统解析器回退陷阱随后同包四阶段独验通过 6 正/4 拒绝：实际容器 hosts 两域名
先完成业务，仅增 exact DNS 选择器后 SERVFAIL/丢包均由核心结束且无系统回退，
未匹配名字前后正控制通过，拒绝 nonce 零到达。实际进程的 loader 与映射核心分别
绑定，材料、hosts、宿主解析配置及原 WS 恢复后精确清理。前三轮取证/顺序失败保留；
本轮只补固定客户端 IPv4 TCP 回退边界，不补 UDP、IPv6、WARP 或重启。

同包 UDP 最小补验四阶段独验通过 9 正/7 拒绝：TUIC、SS2022 基口/默认别名、
删除别名及原 WS 恢复，11 个有效 UDP nonce 各一次、3 拒绝零到达，
22 份实际配置/URI 与运行二进制一致，原材料/调度恢复及精确清理完成。
首轮抓包准备受 AppArmor 拒绝，改为
父进程预开私密输出后真实自检通过，未修改安全策略；原失败仍保留。
Hy2 探针和默认别名替换 CLI 未重复，旧 TUIC 超时根因未定，
不扩展自动跳跃、IPv6、重启或完整管理支持。

随后同包路由/UDP 合并重启补验四阶段通过 14 正/10 拒绝：纯 sing-box 的
hosts/DNS、解析后 IP 阻断与认证 SOCKS5 TCP，以及 TUIC、SS2022 基口/
默认别名 IPv4 UDP，在一次真实整机重启后由原容器自然恢复。6 个 TCP 原点
nonce、18 个有效 UDP nonce 各一次，6 个拒绝 UDP nonce 零到达；24 个独立
抓包窗口、96 份抓包请求/应答原件、四档断网独验及 10 项实物篡改负控通过。
原 WS、材料/权限/调度及累计保持已核，远端和本机测试资源精确清理。
前三轮失败原档保留，未用新成功解释旧 TLS EOF/TUIC 超时；透明始终关闭，
不证明透明启用重启、SOCKS UDP、IPv6、自动跳跃、其它客户端或完整能力。

3D.11–3D.13 提供协议菜单 `14/15/16` 与
`edit --protocol-add/--protocol-remove/--protocol-rebuild`。
新增接受已有受管 v1/v2/v3，旧规格仅在成功确认后迁移；
默认源核心，可选 Xray/sing-box 并启用副核心，主核心保持，跨核心拒绝宿主集成。
复用源 UUID、地址和已有 TLS，只追加一个入口，不扩账号授权；
Reality 仅从 Reality 派生。无 TLS 部署新增首个 TLS 协议可显式选择受管/导入/
DNS-01/HTTP-01 standalone 证书，复用候选证书和配置恢复事务，不迁移已有 TLS 域名。
ACME 预览只校验计划，确认后才申请并验证完整候选，不自动登记续期。
首次 SS2022 新增生成独立服务器/用户密钥，私密候选文件冻结复验，不进 argv/预览；
同 UUID 已有 SS 保留原密钥。删除与重建仍要求 v3。
删除沿用账号最后关联、主核心、共存和 Fail2ban 门禁并清理入口附属配置；
重建保留完整规格，按现有候选事务统一验证和重建。
复制/派生/删除共用实现，fallback 复制保留共享后端，不同协议新增分配内部监听。
完整管理及原生宿主/arm64/公网验收继续 `deferred`。

3D.14 提供“安装与重装”的重新选择向导与 `reinstall --spec` 完整规格路径。
重装允许替换核心、入口、账号与路由，成功时撤销旧分享组授权；
保留累计账本、证书、ACME、独立资产和恢复快照，失败恢复旧配置及分享组。
向导拒绝宿主集成、Reality 共存、跳跃和控制角色；完整规格仍沿用各转换门禁。
Linux amd64 三项定向及一次完整合同 57/57、347 项规格差分通过，
完整入口 `374895 ms`、Jobs 6，详细证据见实施计划。
真实发布及完整管理继续 `deferred`。

3D.15 提供证书菜单 `10` 与 `edit --tls-migrate` 的已有 TLS 域名迁移，
显式选择受管/导入/DNS-01/HTTP-01 standalone 证书。
仅改变 TLS 域名和等于旧域名的 TLS 连接地址，其余规格、账号、分享 token、
累计和独立资产保持；失败沿用现有恢复。ACME 预览不申请证书。
旧续期登记不迁移，活跃 webroot 按 3D.19 在迁移成功后停用；宿主集成、Reality 共存、
跳跃及控制角色继续拒绝。验证结果见实施计划，公网 CA 验收继续 `deferred`。
Linux amd64 entries/menu 定向、同快照静态检查和完整 57/57、
347 项规格差分通过；完整入口 `382722 ms`、Jobs 6，本批无失败重跑。

3D.16 将 ACME 成功后的续期入口接入首配/重新选择、首个 TLS 安装、
域名迁移和证书菜单申请/续期；交互默认否，可复用原参数直接启用。
非交互编辑显式加 `--tls-auto-renew`，仅 DNS-01/standalone 接受；
预览和取消不登记，受管/导入证书保持原流程。
登记沿用独立恢复事务，失败返回错误并明确保留成功配置与证书。
不迁移旧登记、不暗中开放 webroot；完整状态仍按现有边界。
Linux amd64 `docker-setup-tls`、`docker-menu`、`docker-phase3-entries` 定向，
同快照静态检查及一次 `docker-contracts -Jobs 6` 通过；合同 57/57、规格差分 347 项，
完整入口 `409194 ms`，本批无失败重跑。公网 CA、真实宿主调度和新部署 webroot 引导继续 `deferred`。

3D.17 新增 Nginx TLS `21–25/27/29` 的首配、首个 TLS 和域名迁移 webroot 引导：
证书选项 `5` 与 `--tls-webroot <邮箱>` 先临时运行仅 HTTP-01 的固定 Nginx，
再由正式配置持久监听双栈 80，可显式接续 schema 3 自动续期。
预览/取消不启动挑战，失败和信号复用现有恢复；旧登记不迁移，
活跃旧域名 webroot 按 3D.19 衔接停用。公网 CA、原生宿主与 arm64 等边界保持。
四项定向与 Bash/ShellCheck error 通过，真实非 root Nginx 双栈 token 及四类 404 通过；
集中 `docker-contracts -Jobs 6` 一次通过，57/57 合同、347 项规格差分，
入口 `382523 ms`，排队 `3989 ms`。证据
`.tmp-regression-docker-673f7ecc870f4537aff98efed3ee5509/`；
工具镜像 Nginx 自检不代替固定发行镜像、公网 CA 或真实宿主调度验收。

3D.19 允许已有 TLS 域名通过专项迁移跨过活跃旧 webroot 续期保护，
配置成功后用独立事务停用旧登记，再沿原选择登记新域名；
预览、取消及配置失败保留旧登记。旧证书、ACME 账户与其它域名登记保持，
普通配置、关闭入口和回滚的保护不变。续期调整失败返回错误并保留成功配置，
提交后中断可能需手动重试旧登记停用。公网 CA、原生宿主/arm64 及完整管理继续 deferred。
Linux amd64 续期及静态检查通过；完整合同 56/57 通过，唯一 entries 测试预期
修正后定向补验通过，347 项规格差分通过，未重复全套；详细证据见实施计划。

5B.4g 已接入区域子菜单 `7` 与 CLI 的自定义直连例外单条原位替换，`8` 查看路由状态。
仅修改已有非空 `.routing.region.allow_domains`；保留次序、区域模式、固定八条例外及
其它配置，拒绝缺旧项、重复新项、同值、CSV、未启用或空名单。固定默认例外不可替换。
`routing-tools`、`internal-206-routing-rules` 与完整菜单状态继续为 `deferred`。
只读 `routing-status` 已提供跨策略 `full/domain` 域名层级覆盖诊断，
按标签边界比较并保留原精确重叠；另报告跨策略 `full/domain/keyword`
正文包含 `keyword` 的确定关系，不查询 GeoSite 成员、DNS 或最终流量。
5B.4r 菜单 `17 → 45/46` 与 CLI 提供已有手工 IP 名单的显式解析后阻断，
限单 sing-box、无副核心，支持 WARP/IPv6 出站组合，目的 IP 可为双族。
每条实际路径按出站地址族从 hosts/指定 DNS/local 解析一次，重新阻断后立即选路，
代理使用经检查的字面 IP；
DNS 失败拒绝，Direct 例外优先，缺省字面模式及其它配置保持。
新字段 `block_ips.resolve_domains:true` 由独立 bundle marker 保护，组合另需 egress marker。
Xray `IPOnDemand` 的代理重解析与 DNS 失败回退可绕过判定，继续 deferred；
完整区域及宿主过滤也不升级支持状态；WARP 本地加密 Peer 不替代公网实际出口验收。

5B.4t 菜单 `17 → 14/26/27` 直接录入 IP/CIDR CSV，CLI 增加
`--block-ips-csv`、`--block-ips-add-csv` 和 `--block-ips-remove-csv`。
仅去每项首尾空白，保留 IPv6 写法和 CIDR 主机位；复用已有私有候选、校验和事务，
保持 1–256 项、固定 `geoip:cn`、整批缺项拒绝、删空关闭及解析模式保留。
原 JSON 接口继续提供，不扩展 schema、渲染、权限或完整路由支持状态。

5B.4h 已接入菜单 `17 → 34/35/36` 与 CLI 的已有非空 selective SOCKS5 域名增删/单条替换。
未启用/global 拒绝；追加稳定去重、合并最多 256 条，删除缺项整批拒绝，
替换拒绝 CSV/缺旧/重复新/同值并保留位置。非空只改 `domains`，冻结上游、凭据及其它配置；
删空关闭整个 SOCKS5，重新启用须录入或导入凭据，不切 global。定向合同、菜单 PTY 与完整 49 项回归已通过，
不新增 schema/marker 或宿主权限，不升级上述整体 `deferred` 状态。

5B.4i 已接入菜单 `17 → 37` 与 `edit --hosts-replace <已有精确 FQDN> <新单字面 IP>`，
该单键替换操作不负责新增、删除或批量编辑，分别见 5B.4j/5B.4w。key 只将 ASCII 字母转小写，不去空白，
IP 原文保持；空白、尾换行、CSV、规则前缀和坏地址返回 `2`，缺键、未启用、同值返回 `15`。
其它 hosts 键、路由、完整配置、分享 URI、订阅和累计流量保持，复用原预览/确认及健康/信号恢复。
原私有 JSON 整组入口保持，不扩 hosts 语义、schema、marker、权限或状态。
DNS/hosts 定向与菜单通过，集中完整 49 项回归通过；这是有限管理增强，原生完整迁移及整体状态仍 `deferred`。

5B.4j 接入菜单 `17 → 38/39` 与 `--hosts-add <精确 FQDN> <单字面 IP>` /
`--hosts-remove <精确 FQDN>`。新增可创建缺省映射，仅接受缺失键；重复键及合并超
256 项返回 `15`。删除要求已有键，缺键/未启用返回 `15`；删空关闭 hosts，
其它 routing 存在时保留。ASCII 小写、不去空白、IP 原文及非法输入 `2` 沿用；
冻结精确单键变换之外的完整配置、URI/订阅/累计，不新增 schema/marker/权限/状态。
Linux amd64 增删定向与菜单 PTY 通过，集中完整 53 项回归通过；完整状态保持 `deferred`。

5B.4k 在现有路由状态追加只读 `domain_rule_overlaps`，按完整规则字符串列出
Direct/Block/IPv6/WARP/SOCKS5 候选顺序及优先者，包括区域合成的域名规则。
同策略重复来源去重，global 出站不参与；旧手工 `direct_block_overlaps` 语义保留。
优先者只针对相同完整 selector，不推断包含关系、分类成员、IP/BT、HTTP 中继或实际流量。
完整冲突检测、区域管理及原生宿主/arm64/公网验收仍 `deferred`。

5B.4l 接入区域菜单 `9` 与 `--region-mode <both|domain|ip>`，
仅切换已有 `.routing.region.mode`，保留自定义例外顺序、固定八条例外及其它配置。
同模式或未启用返回 `15`，非法值返回 `2`；原 `--region` 整组替换语义保持，
菜单 `1`–`3` 明示替换自定义例外、留空清空。完整区域管理和整体状态仍 `deferred`。

5B.4u 与 5B.5a.2 将 SOCKS5 上游/认证、HTTP 中继认证/来源接入直接录入，
旧私有 JSON CLI 保留。凭据隐藏输入并通过标准输入进入私有候选，
完整校验和一次确认沿用原事务，不扩 schema、核心、权限或公开支持状态。
HTTP 来源必须明确填写，SOCKS UDP 与 sing-box HTTP 来源限制保持。

5B.4w 将菜单 `17 → 8` 与交互 `--hosts-input` 接入 hosts 批量录入：
一个字面 IP 与 1–256 个精确 FQDN 整组替换，域名去空白、ASCII 小写和去重，
拒绝空项、规则前缀及通配符；仅交互 TTY，空/0/EOF 取消，原私有 JSON CLI 保留。
复用完整校验、冻结比较、一次确认和失败恢复，不扩 schema、权限或支持状态。

5B.4v 将已有 WARP Peer 七字段接入菜单 `17 → 20 → 1` 与交互 `--warp-input`，
隐藏私钥、stdin 写入私有候选，旧 JSON CLI 和原完整校验/恢复事务保持。
仍不注册 Cloudflare 账号或保证公网出口，完整路由管理继续 `deferred`。

5C.9a 仅补固定 amd64 sing-box 1.14.2 客户端前置：Hy2 接受范围字段，
TUIC 拒绝 `server_ports`，两者单端口基线均通过。Hy2 两个现有 UDP alias
分别通过双栈严格 TLS、认证与 TCP/UDP；范围客户端跨 5.1 秒保持业务，
精确包计数仅记录观察，不证明两族都切换或新 QUIC 握手。
未新增生产跳跃合同、菜单或宿主规则，完整跳跃和协议管理仍 `deferred`。

5C.9b 仅补隔离双栈 iptables-nft DNAT 到现有宿主发布口的启用/撤销/重建前置，
随机链/token 和精确逆序撤销保留 Docker 与模拟外来 NAT 规则正文。
撤销用此前无跳跃流量的第二来源，重建同来源恢复；均为新客户端进程。
沿用默认 userland-proxy，不证明直达容器 DNAT、生产持久归属、旧会话撤销、
范围冲突、重启/卸载或自动跳跃，不升级完整支持状态。

5C.9c.1–2b 为内部端口跳跃前置：只读范围冲突检查、固定 state/token 的
双族 audit/health/clean、全生命周期 flock、原子 intent/active 及 TERM/INT 清理。
已核验的同参数残留可精确撤销并换 token 重建；不同参数在撤旧前拒绝。
跨进程无标记空链、state/lock 替换和未知布局保留并拒绝，不删除 conntrack。
health 只证明自有双族布局；目标发布归属、菜单/Compose 接入、旧会话排空、
原生宿主/arm64、公网、整机重启和卸载仍待验，完整跳跃与协议管理保持 `deferred`。

5C.9c.3a 内部只读快照只核对已有双族 Hy2 的完整规格、账号/额度渲染配置、
Compose/镜像与实际健康受管容器的 UDP 发布，输出身份及启用账号数量。
3b 标准真实部署已验证健康快照、重启代次和磁盘漂移拒绝。
3c 只读启动检查另行拒绝运行配置或所选 TLS 文件晚于固定启动时间的
`mtime/ctime`，恢复旧修改时间或同字节替换也拒绝；正常流量累计不受时间限制。
这不证明加载版本、容器挂载视图或墙钟回退下的一致性。
3d.1–2 内部持锁启动事务限已有统计目录、健康单 sing-box 和单个双族 Hy2 入口、
无宿主集成及其它项目容器；可保留生成器默认未运行 ACME profile。
严格采集、一次新候选渲染与正常一次重建后核对新代次；失败或 INT/TERM
仅恢复已验证安全候选，无法确认则核对归属后停止，不回退累计。
Linux amd64 私有 daemon 已验两族新连接的刚跨额度撤销及发布失败恢复；
非合作替换、SIGKILL、原生宿主/arm64、公网、旧会话排空和 net/菜单/schema
启用门控继续待实施或待验，不提升完整跳跃及协议管理状态。
3e.1 同锁启用准备已增加规范范围及唯一双族 listener 前置检查，直接复用启动事务一次，
后验固定输入及新代次，只返回诊断；不写 jumpstate/NAT，不证明范围空闲或授权 net 启用。
账号数仅对应本次启动采用的额度版本，不保证后续累计变化已重新应用。
3e.2a 实验 net run 在 active 提交前后复验全域冲突，仅扣除同快照核验完整的自有
链与规则；外来冲突不阻止精确自有清理。无全域原子预留或实时父子授权，
active state 不能作为最终启用成功，生产启用及管理状态不变。
3e.2b.1 固定 bound 诊断出口绑定实际启动采用的锁、固定输入及 state/live，
前后严格拒绝版本漂移，不重渲染；它不授予 net 写权限。
后续内部只读 Probe、同锁有限写门与持锁持续会话分别验证新挑战、固定投影和失败撤销。
3e.2b.3d 增加 Linux root 独立监督、自取锁与本轮 bound，seq 2 后复验才返回启动 ACK；
状态和停止走 root Unix socket 新挑战及 pidfd，不借用调用者旧锁或保存的 JSON 授权。
commit 前断流不启动持锁 Bash，失败会话保留；commit 后 ACK 丢失可实时查询同一 owner。
停止须净撤销回执、Bash 实际退出和原锁释放后才确认，不自动恢复未知 owner。
3d.1 已验 started 后 HUP 续期、manager TERM 净清理与 manager SIGKILL 后
规则撤销/旧 owner 拒绝。3h 补初始化 INT/TERM 写门与直接子进程回收；
已核验 ready 资源取得净撤销回执后可清会话，较早中断保留未核验证据并拒绝普通变更。
3d.4–7 已接菜单/CLI、v3 持久规格及 restart/update/rollback/down/uninstall 协调，
3f 已验同一 sing-box 客户端双族跨两端口自动跳跃，3g 分享复用原协议生成器。
3i 监督启动/重启共用 120 秒推进预算，更新/回滚 840 秒，交接不重置；
到期停止授权/成功 ACK，原 Bash TERM 与 finally 共用 90 秒停止等待。
活动会话无总时长限制，等待到期保留未核验证据，不承诺内核撤销上界。
3j 已验真实 Bash SIGKILL 后双族 NAT/state 撤销、退出容器和 owner/stage/锁留证，
查询/停止/新启用及生命周期命令拒绝接管，不将其当作正常净停止。
5C.9d 将同一范围管理扩展到单个双族 TUIC，协议身份、真实入站类型和 TLS 逐代核对；
保存、启停、清除、restart/update/rollback 沿用既有监督和净撤销。
新 TUIC 配置要求 `x-padm-port-hopping-tuic`，Hy2 旧包子集保持。
活动 `share` 默认 TUIC 范围首端口，`share <端口>` 为两协议输出普通单端口 URI，
只允许活动范围内端口，不改静态订阅；固定 TUIC 客户端无原生范围字段，不宣称自动跳跃。
5C.9e 增加 `port-hopping recover --preview` 与
`--confirm PADM-DOCKER-HOPPING-RECOVER`，跳跃菜单 `8` 先预览再确认。
仅同 boot/namespace 内原 manager/Bash 代次均结束、绑定的 stage 路径/child/target/
root-data-net 投影及部署锁仍匹配、
精确子容器退出 `0`、state 消失且双族 NAT 无残留时清理，活跃/未知/漂移均拒绝留证。
持目录描述符拒绝本次核验/清理期间替换；既有证据不记录 stage/session 历史 inode，
不能识别此前同内容重建，合作锁不抵御任意特权替换。
返回 `recoverable/stopped` 与完整 `saved`，保留规格、账号和累计，不删 conntrack；
清理后须显式 `start` 建立新代次和挑战，不用旧 JSON/tuple 授权。
旧无 spec 部署先用 `edit --spec <完整原始输入>` 匹配实际部署接入，
保留账号配置与累计，再保存范围并显式启用；不从运行配置推造完整规格。
本地 amd64 旧接入定向 25.819 秒、TUIC 恢复真实 53.793 秒、
Hy2 自动跳跃及恢复链 105.324 秒通过；集中合同一次 57/57 组、含 141 项监督合同，
入口 428.109 秒、Jobs 6/tmpfs、排队 335 ms、`cache_hit=false`。
后续恢复改动优先 `docker-port-hopping-recovery-real`（Jobs 2），
Hy2 自动跳跃使用 `docker-port-hopping-auto-real`，不另行重复旧长生命周期集合；
完整证据 `.tmp-regression-docker-7c7189dcb0f348d88174f898f342d922/`。
5C.9f–5C.9g 补固定官方 Mihomo `v1.19.28` 的原始分享 URI 导入验收。
Hy2 共用生成器保留 `upmbps/downmbps`，同时增加等值 `up/down`，
保持客户端方向，修复该客户端转换时丢失 Brutal 带宽；仅测试依赖，不新增生产核心。
`docker-port-hopping-share-real`（Jobs 2）分别在独立 netns 核验
Hy2 Brutal + Salamander/Gecko 原范围 URI 的同进程双族跨端口 HTTP，
以及 TUIC 首尾普通 URI 的双族连接、错误账号拒绝与停止净撤销。
Hy2 使用客户端原生默认 30 秒随机换端口，观察上限 300 秒，满足即停。
生成器合同与配置定向分别 127.283 秒、29.466 秒通过，
分享组合真实 146.808 秒、集中完整合同 57/57 组 555.266 秒通过；证据见实施计划。
停止后的新连接探针带齐实际带宽/混淆参数，并先用同参数证明范围首尾端口均可连接；
Hy2/TUIC 停止后再由新客户端进程验证拒绝。三种独立场景按入口 Jobs 并行，
本次完整分享专项 284.515 秒通过，累计场景耗时 392.462 秒；随机选端口仍可能拉长等待。
自动恢复、其它客户端导入、TUIC 客户端自动跳跃、
旧 conntrack 排空及原生宿主/arm64/公网与完整协议管理继续 `deferred`。

3B.4 的 Linux amd64 与 arm64 仿真双核心 TLS、WS 客户端及失败/信号恢复已通过，
证据和剩余限制见[真实 TLS 验收基线](docker-tls-real-baseline.md)。
内部 TLS 夹具不代表新增协议支持；真实 DNS、完整宿主重启、原生 arm64 和可信发布仍待验。

## 状态定义

| 状态 | 含义 |
| --- | --- |
| `supported` | Docker 配置合同、控制命令和 Compose profile 已能完成该能力。 |
| `host-integrated` | 能力依赖宿主内核、接口或防火墙；只能通过显式 `net-*` profile 使用。 |
| `deferred` | 原生已有能力，Docker 完整管理或所需验收尚未完成；已交付子能力以逐项边界为准。 |
| `unsupported` | 当前 Docker 版本不提供，也没有可安全复用的现成入口。 |

协议的 `status` 只表示通过首次向导或 JSON spec 配置并运行的能力；`management_status`
另行表示原生协议管理工作流的迁移状态。初始配置可运行不代表完整菜单管理已支持。

3D.26 按当前原生菜单实际动作逐协议验收管理状态，不再把全部协议固定为 `deferred`。
16 个公开协议的新增、复制、字段编辑、保身份重建、删除、
链接刷新和失败恢复形成闭环，配合已有账号/分享、TLS 及协议专项合同，标为 `supported`。
这里的支持范围沿用各协议行中的核心和组合约束；公网、arm64、全机生命周期及其它客户端
仍独立验收。Hy2/TUIC 的范围管理限单 sing-box、单个双族入口和手动监督，
不承诺崩溃或开机自动恢复，TUIC 不宣称客户端自动换端口。
`1/2/26` 补齐 v3 Xray Reality ML-DSA-65 生成/复用、配对校验、配置和 `pqv` 分享传播；
仅参数重生成时按原生 `target_host:port` 的 SNI 探测段决定，独立 SNI 的可用性不由此证明。
`21–25/27/29` 补齐 `--protocol-rebuild ID --repair-nginx` 及菜单 `3 → 8 → 21`，
只豁免受管 `default.conf` 正文损坏或缺失，其它配置、部署、权限和属主仍严格核验，
站点 Fail2ban 组合拒绝。未保护 WS 21 可正常增删与改端口，受保护来源保持冻结。
下文早期阶段的“完整管理尚未交付”是当时的结论；当前协议管理状态以本节及逐项表为准，
不改变其它功能或环境验收的 `deferred`。

3D.27 补验已确认固定 sing-box `1.14.4` 客户端与当前锁定 Xray `26.10.31`
的 Reality gRPC 不兼容：服务端要求 `X25519MLKEM768` key share，
客户端握手实现主动剔除它，实际 ClientHello 与源码一致。旧包整轮 exit 1，
虽 XHTTP ML-DSA 正反例及 sing-box 同核 gRPC 子项通过，不能视为全部互通通过。
这条客户端边界与服务端协议管理、跨核心复制入口的能力分别验收；
删除过滤的本地 Chrome 候选已通过同一整轮及独立认证反例，未修改认证或连接参数。
独立 `1.14.4-padm.1` 已发布，原生 amd64/arm64 构建、功能检查及 Alpine smoke
均通过；正式下载资产摘要、构建身份及来源内容核验通过，旧版资产未改。
正式 amd64 与来源包重建候选逐字节相同，正式包镜像的原整轮也通过。
真实 lock 与应用 `3.43.0` 已发布，签名清单及控制包源码核验通过；
普通 ML-DSA 入口固定正式 GHCR 镜像，原整轮 exit 0/32946 ms。
2026-11-05 `.2` 候选补齐共享私钥状态，固定双 share/hybrid-only 的完整客户端源码测试
均通过真实 Reality/VLESS 业务及错公钥/short ID/UUID 拒绝；仅替换测试中的 ClientHello
工厂并核对实际线上 share，不改变认证或验签。完整 amd64 二进制构建、来源包重建一致及
原 Reality/ML-DSA 整轮均通过。其它指纹、未改指纹交付二进制的 hybrid-only 整轮
仍未证明；`.2` 未发布，正式 lock/镜像不变。
来源、结果及正式交付门槛见实施计划 3D.27。
`.2` 双原生架构 Reality 候选门禁已接入构建工作流，手动触发默认只验证；
已签名推送 `724ab2c0`/`57d01126`，远端 run `41950689348` 成功。
amd64、原生 arm64 的候选构建、功能检查、Alpine、原 Reality/ML-DSA 整轮和
固定 share 源码业务/认证拒绝均通过，发布 job 跳过；详细证据见实施计划。
独立自动 Release `41950639031` 的协议分片超 20 分钟取消，长子项尚待定位；
上述候选门禁成功不代表整套 Release 通过，`.2` 仍未发布。

3D.1 已接入逐入口 Reality 参数重生成：菜单或 `edit --regenerate-reality <入口 ID>`
更新私钥、公钥和 short ID，支持两核心 Vision/gRPC 及 Xray XHTTP。
保留 UUID、目标/SNI、端口、其它入口和额度，更新分享链接及已启用的 HTTPS 发布内容；
预览不提交，取消、中断或健康失败恢复旧状态。该子功能为 `supported`，
3D.2 已按当前原生 8 项菜单接入目标检测、目标库刷新、网段/同 ASN 扫描、
A 级分页筛选与切换、独立 SNI 和黑名单；共用原生全部 A/AAAA 最差评分、
PQC 和 CDN 风险算法。缓存选择仍重新验签和复测，再按 Docker 事务确认提交；
扫描和检测不改部署，目标状态保存于 `/etc/padm-docker/data/reality-targets`。
首次配置默认先检测全部候选，再从本次实测 A 级列表中选择；也可手动输入
`host[:port]` 和独立 SNI。候选检测先验证发布签名，不生成账号、不持部署锁，
结果只留在临时目录，返回或最终取消不发布目标库。手动安全 B/C 目标显示质量告警。
扫描进度、非零状态下的有效结果导入和失败批次继续处理共用原生实现，
中断先清理后台扫描再删除临时目录。
公网扫描、部署网络候选可用性及原生 arm64 仍待环境验收；有限 443 共存已交付，范围见对应专项，
协议管理状态接续 3D.26，环境验收边界保持。

3A.3 已通过本地回归：v3 明确主副核心与每个入口归属，两核心合计最多 16 个入口，
菜单和 `edit --spec` 可复制、删除现有协议入口；v1/v2 的配置及备份恢复继续兼容。
Reality 可跨核心复制，删除副核心最后入口会关闭副核心，主核心至少保留一个入口。
复制复用凭据，同 UUID 跨核心共享流量与额度；两核采样全部复验后才写累计，
额度应用失败或中断恢复全部配置，既有身份、核心归属和 WS 内部端口不改排。
3C.2 新增 Xray Reality XHTTP 和 Xray/sing-box Reality gRPC：
首配、完整 v3 规格导入、基础参数编辑、传输派生及本地分享链接已接入。
Vision/gRPC 可跨核心复制，XHTTP 仅限 Xray；副核心首配仍默认 Vision。
双核心暂不能组合宿主集成；目标 bundle 版本与协议/核心支持均需匹配。
3D.4 接入已有 v3 Xray XHTTP 单入口的日常、兼容、流式、单并发预设，以及客户端
XMUX 三键自定义/清除、CLI/菜单状态和统一链接发布。显式 XMUX 进入 URI `extra`，
服务端原固定 XMUX 不变；旧规格和无显式 XMUX 的链接保持，旧包仅拒绝显式对象。
3D.5 增加已有单入口的可选 `xPaddingBytes` 设置/恢复缺省，规范整数或正序范围
`1..4096`；这是本阶段产品边界。服务端和客户端 URI `extra` 同值并合并 XMUX，
显式字段要求 `x-padm-xhttp-padding`，缺省旧包和旧链接保持；`0`/`0-0` 拒绝，
不能关闭，clear 恢复 Xray 缺省 `100-1000`。菜单、状态、冻结与事务已接入。
3D.6 增加已有单入口的 `noGRPCHeader`/`noSSEHeader` 布尔开关与清除，
显式 `false` 保留，缺省不补字段；任一键存在要求 `x-padm-xhttp-headers`。
客户端 stream POST 的 gRPC 首部与服务端下载 SSE 首部分别控制，
`packet-up` 原本没有 gRPC 请求首部；三模式的固定 Xray TLS/h2 首部对照通过。
3D.7 本轮实施并已在本地 Linux `amd64` 容器验收四项原生 packet/stream limits：
`scMaxEachPostBytes`、
`scMinPostsIntervalMs`、`scMaxBufferedPosts`、`scStreamUpServerSecs`。
前三项接受 `0..2147483647` 整数，最后一项接受同范围整数或正序范围；
`0`/`0-0` 保留在 spec、server 和 URI，状态显示核心默认
`1000000/30/30/20-80`，显式字段要求 `x-padm-xhttp-limits`。
菜单 `12`/`13` 与 `--xhttp-limits`/`--xhttp-limits-clear` 已接入；
空输入采用默认值，`default` 对前三项保存零。清除删除字段，缺省不补 spec/URI；
其它编辑保留，复制/派生继承，状态的 `limits_explicit` 区分显式字段。
3D.10 合批接入菜单 `14`–`17` 与 CLI `--xhttp-mode`、`--xhttp-path-host`、
`--xhttp-advanced`、`--xhttp-defaults`，状态同时显示 path/host。
模式限 `auto/packet-up/stream-up`；路径和非空域名 Host 成对修改，沿用规格校验。
高级参数一次设置 Padding、四项 limits、两项首部，保留 mode/XMUX；
推荐恢复显式写入 `auto`、XMUX `16-32/600-900/1800-3000`、
Padding `100-1000`、首部 `false/false`、limits `1000000/30/30/20-80`，保留 path/host。
仅相应字段豁免冻结，复用既有能力门禁及发布/失败恢复，不扩 schema 或支持状态。
3D.23 菜单按普通/高级/实验分组并保留原编号；参数回车采用本次状态的当前值。
新增 `23/24` 与 `--xhttp-concurrency` 只改 XMUX 并发，保留另外两键及 mode，
原无 XMUX 时初始化默认请求数和复用秒数；沿用原能力门禁、锁与发布事务。
`docker-menu-xhttp` 可独立验证交互，完整菜单保留相同场景。
3D.23 Linux amd64 菜单/编辑/回滚/分发定向通过，源码摘要与唯一集中完整合同相同；
完整 `58/58`、`469466 ms`、Jobs `6`、cache=false，TERM 退出清理断言通过。
证据 `.tmp-regression-docker-923b1a3b57b043a2820ee249f5f3568b/`，成功输入已清。
3D.10 Linux amd64 XHTTP/菜单定向通过，集中完整合同 57/57 一次通过，`380824 ms`；
定向和完整源码摘要相同，临时输入已清，真实客户端矩阵复用既有证据。
3D.20 接入菜单 `18/19` 和 `--xhttp-request-headers`/`--xhttp-request-headers-clear`，
管理已有 v3 Xray XHTTP 单入口的客户端请求首部；1–8 项，名称为 1–64 位字母/数字/连字符，
以字母或数字开头且忽略大小写唯一，值为 0–256 位可打印 ASCII。
拒绝 Host、连接控制、Content-Type 和 Referer 等核心保留字段；清除删除字段，
显式字段要求 `x-padm-xhttp-request-headers`，状态、服务端配置和 URI 同步。
预设/高级参数/推荐恢复保留，复制/派生继承；不提供服务端响应首部或访问认证，
内容会进入分享链接和订阅。完整管理继续 deferred。
本地 amd64 合同、菜单、真实 TLS/h2 与 Reality 链路通过；集中完整合同
57/57、353 项差分，入口 404.019 秒，合法长转义 JSON 补验 50.896 秒。
新增 `docker-xhttp-headers` 直接复用已有分片，后续仅跑匹配定向。
3D.21 增加同入口额外端口的上下行分离：菜单 `20/21`、
`--xhttp-download`/`--xhttp-download-clear` 管理可选 `xhttp.download_port`，
要求 `x-padm-xhttp-download`。端口必须是同一 v3 Xray 协议 `2` 入口已登记的
非默认分享别名，拒绝基础、默认分享、其它入口和未登记端口；沿用已有后端及端口发布。
状态增加 `download_port`（缺省 `null`）和 `download_enabled`，
统一 URI `extra.downloadSettings` 指向本入口服务器与所选端口，
Reality 公钥/short ID/SNI、路径/Host 和其它 XHTTP 参数随来源更新，下行模式固定 `auto`；
服务端配置不投影 `download_port` 或 `downloadSettings`。
预设、高级参数、推荐恢复保留绑定，复制/派生只保留源入口绑定，新入口清除，
不能借用源入口的别名。
新增 `docker-xhttp-download` 复用验证、发布、失败恢复及复制/派生分片；
本地 amd64 下行定向/菜单/真实链路分别 33.797/60.831/26.798 秒通过，
真实 5 入口/20 业务及 4 个坏下行端口拒绝通过；集中合同 57/57、
365 项差分，407.727 秒、Jobs 6、排队 318 ms、`cache_hit=false`。
3D.22 增加菜单 `22` 和 `--xhttp-download-settings` 的独立下行客户端元数据，
完整显式 `xhttp.download` 对象与 `download_port` 互斥，设置任一形式清除另一形式，
菜单 `21`/`--xhttp-download-clear` 清除两类绑定。地址为域名或严格 IPv4/IPv6，
端口 `1..65535`，SNI/Host 为域名，安全路径与上行相同；
模式 `auto/stream-one/packet-up/stream-up`，TLS 仅接受单一 ALPN `["h2"]`/`["h3"]`，
Reality 要求公钥和 short ID，安全类型字段不得混用，其它字段拒绝。
要求 `x-padm-xhttp-download-settings`，旧无字段规格与原下行端口子集兼容；
状态新增 `download_settings`，URI 投影该对象地址、安全身份及三项 XHTTP 参数，
同时沿用入口显式设置的 `xPaddingBytes`，服务端不投影客户端字段。其它编辑保留，复制/派生只清新入口绑定。
外部前置必须已部署并汇入同一 XHTTP handler/认证，不自动建设 TLS/H3/CDN
拓扑，不支持无会话关联的独立后端。本地 amd64 定向 62.650 秒、真实 28.090 秒通过；
真实复用既有入口，不另行启动旧 3D.21 矩阵，同一入口仍执行原首部 18 项和原业务 20 项，
新增 TLS h2/h3/Reality 同 handler 前置的 12 项回显及 8 项坏身份拒绝。
唯一一次集中合同 56/57 分片、386 项差分通过，483.718 秒、Jobs 6、排队 317 ms；
新增菜单取消场景检查点失步，修正 INT 返回和等待截止后，菜单单独补验 61.201 秒通过，
其余未变分片复用本轮证据，不记为同一次 57/57。完整证据
`.tmp-regression-docker-6423ec078ca84c4e88274c4ef55c7378/`，菜单补验证据
`.tmp-regression-docker-87308a5670734e82947e2c497a808970/`。
当前原生菜单的四项 `sc*` 参数已覆盖。2026-10-24 正式 `3.41.5`、
Debian 13 amd64 普通 bridge 的 packet-up/stream-up，固定 Xray `26.3.27`
与 Mihomo `v1.19.28` 各通过 1 MiB、8 MiB 双向 SHA256 校验，共 8 组、
16 个方向；服务端与 URI 的 `scMaxEachPostBytes=16384` 一致。
本地 `docker-xhttp-real -Jobs 2` 复用既有前置矩阵，新增 Reality/h2/h3
两模式各两尺寸共 12 个大流检查，入口 29.061 秒通过；负例收到一个业务字节即失败，
避免部分正文后断流被误判为拒绝。一次既有小回显握手超时及原生首轮夹具断言失败保留。
上述证据只关闭固定组合的大流完整性子项。2026-10-25 的 5C.2f.9 固定正式
`3.41.6`、同一 Debian 13 amd64/IPv4/bridge 和 Xray `26.3.27/d2758a0`，
补齐 12 主例（8 正/4 拒）、8 份原始抓包的离线独立解密。按 1 MiB、错 UUID、
8 MiB、60 秒观察顺序，packet-up 实测 POST `65/1/513/206`，
stream-up 实测 `1/1/1/1`；正例全部双 END_STREAM/200，packet-up 单次正文
不超过 16384 字节、session 序号跨连接连续，stream-up 不套该上限或固定次数。
28 个有效原点事务各一次，两个错误身份 nonce 零到达；持续例各复用同一业务连接
12 次，观察约 60 秒、实际业务跨度 56.017/56.026 秒，只关闭该有界观察子项。
两份独立断网全档核验和 4 项实物篡改负控通过，正式/outer/verify 恢复全 `0`。
观察器接入已有 `docker-xhttp-real`，复用固定二进制和工具镜像；新增 TLS/Reality
双模式 4 例及 19 项负控，定向入口 66.724 秒通过。同源码前轮既有 reality-auto
超时保留，不倒推根因，不重复 daily/full。
2026-10-26 本地 Docker `docker-xhttp-real -Jobs 2 -ForceRun` 增补固定 Mihomo
`v1.19.28` Reality 的实际计数：packet-up `65`、stream-up `1`，并通过
取消生命周期和合成服务端先 FIN 负控；该项是本地容器证据，不是公网 Mihomo
验收。性能/长时稳定、正式原生 h3/CDN、其它环境及完整管理继续 `deferred`，
透明代理保持关闭，整体计划未完成。
填充字节分布、抗识别、长时复用和吞吐收益未证明；本地 amd64 合同、菜单、
定向 limits 30.079 秒、真实 XHTTP 25.743 秒、菜单校正后 55.976 秒、
dispatcher 2.217 秒，完整 `docker-contracts` 一次通过（383.362 秒，
345 项差分，`Jobs 6`、`queue_wait_ms=320`、`cache_hit=false`）。
真实覆盖 5 个入口、20 条业务请求及 32 KiB POST 大于 16 KiB，server/URI
与 spec 一致；首次菜单标签不匹配失败证据保留，校正后通过。
3C.3 新增 sing-box Hysteria2：首配、完整 v3 规格导入、参数编辑、复制/删除及本地分享链接，
支持单 UDP 入口、BBR/Brutal、Salamander/Gecko 和 HTTPS 伪装；复用 TLS 和 UUID 流量账号。
3C.3a 接通 Gecko 首配、已有入口类型切换及分享；要求 `x-padm-hy2-gecko`，
旧无混淆/Salamander 子集兼容，包长等高级参数不开放。
5A.1c 接入已有入口的受管本地网页：先发布目录/notes/photos/docs，再设置 `local`；
固定只读目录、无混淆、静态模式，拒绝任意 file URL；Nginx 混合部署共用网页。
local 启用期间默认页/302/混淆拒绝，关闭保留内容；纯 Hy2 静态准备与 local
要求新能力标记，旧默认/HTTPS 子集兼容。
带宽为服务端方向，链接转为客户端方向；包含 Hysteria2 时暂不接受宿主集成。
真实 amd64 的 BBR/Brutal/Salamander/Gecko 各 IPv4/IPv6 共 8 条 HTTP proof 已通过；
端口跳跃限下述内部监督的单 sing-box、双族 Hy2 手动管理；
第三方导入 UI、公网宿主入口和原生 arm64 未验或尚未开放。
3C.4 新增 sing-box AnyTLS：v3 首配、完整规格导入、通用字段编辑、同核复制/删除及分享链接，
支持 TCP 双栈，复用受管 TLS 和 UUID 流量账号；TLS 域名与凭据按身份合同冻结。
真实 amd64 的 IPv4/IPv6 两条 SOCKS HTTP proof 已通过；包含 AnyTLS 时暂拒绝宿主集成。
AnyTLS 单独部署不能发布 HTTPS 订阅，组合至少一个同域 Nginx TLS `21–25` 入口后可包含 AnyTLS 链接。
3C.5 新增 sing-box NaiveProxy：v3 首配、导入、通用字段编辑、同核复制/删除及原生分享 URI，
仅监听 TCP，入口域名与 TLS 域名一致；UUID 作为用户名、密码和统计标识，不添加 `name` 字段。
真实 amd64 双栈 SOCKS HTTP proof 及 UUID 正上/下行计数已通过；宿主集成、QUIC 和独立 IP/SNI 覆盖未开放。
3C.6 新增 sing-box Shadowsocks 2022 AES-128 多用户：v3 首配、导入、通用编辑、
同核复制/删除与 SIP002 分享链接，TCP/UDP 双栈，不需要 TLS。
服务器/用户密钥分别生成，UUID 共享统计额度；超额移除入站，解除额度恢复原输入。
真实 amd64 双栈 TCP/UDP、UUID 正计数、服务器密钥单独认证拒绝及超额/恢复通过。
Docker 账号子命令支持 SS 账号创建、复制、授权关联/移除、独立密钥轮换及失败恢复；
3D.24 新增菜单 `9 → 19` 与 `edit --rotate-ss-user ID`，仅轮换已有 v3 sing-box
协议 `30` 的选中入口自用用户密钥，保留服务器密钥、UUID、同 UUID 其它入口、
独立账号密钥、额度与累计。主订阅/自用 URI 更新，独立账号分享组内容保持，
客户端须重新导入；专项、amd64 双族 TCP/UDP 真实探针及完整合同通过，
3D.25 增加菜单 `9 → 20` 与 `edit --rotate-ss-server ID`，只修改选中入口服务器密钥；
自用/独立账号用户密钥、其它入口、授权/token、额度与累计保持，该入口所有客户端须重新导入。
3D.25a 补正式 `3.41.5`、Debian 13 amd64 普通 bridge 的公网 IPv4 TCP 原生验收：
固定 Mihomo 原生导入 SIP002，五阶段 `17` 正/`9` 拒绝及两入口、独立账号、
精确字段/累计保持、原 WS 恢复通过，归档已独立断网核验。
本轮不覆盖 UDP、IPv6、重启和旧连接排空；宿主集成与完整管理仍未开放。
3C.7 新增 sing-box TUIC：v3 首配、导入、通用字段与拥塞/认证超时/心跳/0-RTT 参数编辑、
同核复制/删除及分享链接；单 UDP 双栈入口，复用受管 TLS 与 UUID 流量账号。
默认 `cubic`、`3s`、`10s` 和关闭 0-RTT；有限范围转发见 5C.9d，宿主集成及完整管理尚未开放。
3D.8 合批提供协议菜单 `12/13` 与 `hy2-status/tuic-status`：
Hy2 单入口 BBR/Brutal 带宽专项，Brutal 一次设置模式和服务端双向速率，
BBR 保留原速率；TUIC 单入口拥塞、连接参数、0-RTT 和推荐值恢复。
时长、速率沿用现有规格边界，只豁免选中字段，保留其它入口、身份、TLS、
Hy2 混淆/伪装及累计额度；菜单开启 0-RTT 默认否并提示重放风险。
已有生成器、URI 与发布/失败恢复事务复用，完整管理仍 `deferred`。
Linux amd64 定向 TUIC（含 Hy2）152.468 秒、菜单 59.860 秒、
dispatcher 1.630 秒，完整合同一次 393.961 秒通过（Jobs 6、排队 363 ms）。
TUIC 首轮测试基线不匹配已修正并补跑，不放松其它字段冻结；静态/独立复核通过。
3D.9 将同一 Hy2 菜单扩展为 Salamander/Gecko/关闭混淆和 HTTPS/local/关闭伪装，
对应 `--hy2-obfs/--hy2-masquerade`。密码复用静默输入或严格私密 JSON，
local 先校验已发布受管 static 且无混淆，只豁免所选字段，沿用旧包能力门禁。
Hy2 定向 106.702 秒、菜单 57.549 秒及完整 57 项合同 375.917 秒通过；
顺手修正跳跃 stop 夹具的清理观察竞态，生产预算与拒绝留证边界保持。
真实 amd64 三算法各双栈 TCP/UDP、错误密码拒绝、UUID 正计数及同客户端额度拒绝/恢复通过。
3C.8 新增两核心 direct Trojan：v3 首配、导入、通用字段编辑、跨核心复制/删除及分享链接，
TCP/TLS 双栈直连，不依赖 Nginx；UUID 密码与统计标识复用既有共享流量/额度。
真实 amd64 两核各双栈 TCP/UDP-through-TCP、错误密码拒绝、UUID 正统计及同客户端额度恢复通过。
TLS 域名与凭据冻结，fallback、宿主集成及完整用户管理尚未开放。
3C.9 新增 Xray VMess WS TLS：v3 首配、导入、入口与 WS 路径编辑、同核复制/删除及 `vmess://`
分享链接；固定 `alterId=0`，复用 Nginx、受管 TLS 和 UUID 流量账号。
真实 amd64 Nginx TLS/WS 双栈、错误 UUID 拒绝、UUID 正统计及同客户端额度拒绝/恢复已通过。
4A.7 扩展协议 22 复用自身同域 Nginx TLS 入口发布 HTTPS 订阅，隔离 amd64 主/组实链路已验；暂不接受宿主集成，完整管理仍为 `deferred`；
公网宿主入口、第三方导入 UI、业务镜像签名发布和原生 arm64 客户端仍待验。
3C.10 新增两核心 VMess HTTPUpgrade TLS：v3 首配、导入、入口与路径编辑、跨核心复制/删除及分享链接，
固定 `alterId=0`，独立 `httpupgrade` 字段复用 Nginx/TLS、UUID 统计和额度。
Nginx 按入口核心反代，后端端口按核心隔离，TLS 端口全局唯一；路径不附加 `ws`。
真实 amd64 两核心各双栈 TCP/UDP 隧道、大小写域名 Host/SNI、错误 UUID、统计与同客户端额度恢复通过。
4A.7 扩展协议 23 复用自身同域 Nginx TLS 入口发布 HTTPS 订阅，含纯 sing-box 部署，隔离 amd64 主/组实链路已验；宿主集成及完整管理继续未开放。
3C.11 新增 Xray VLESS/Trojan gRPC TLS：v3 首配、导入、通用字段与服务名编辑、同核复制/删除及分享链接。
独立 `grpc_tls` 字段复用 Nginx HTTP/2、受管 TLS 和 UUID 统计额度；后端端口按核心避让，
TLS 端口与 WS/HTTPUpgrade 共享全局池；不支持 sing-box、宿主集成或 fallback。
4A.7 扩展两类 gRPC TLS 入口复用自身同域 Nginx TLS 发布 HTTPS 订阅，无须包含协议 `21`，隔离 amd64 主/组与同名 `subscriptions` 服务实链路已验；完整管理继续未开放。
真实 amd64 两协议均通过严格 CA/SNI、HTTP/2 双栈 TCP/UDP 隧道、错误凭据拒绝、
UUID 正统计及同客户端额度拒绝/恢复；未暴露宿主端口或核心 gRPC 后端。
3C.12 新增 Xray VLESS TCP TLS Vision 与 Trojan TCP TLS fallback：v3 首配、导入、
通用字段编辑、同核复制/删除及分享链接；Xray 直接终止受管 TLS，固定 PROXY v1
回落到 Nginx HTTP/1.1 和 HTTP/2 后端，两个后端端口与现有 Nginx TLS/健康端口共用全局池。
仅 fallback 的 Nginx 不挂载 TLS 私钥、不依赖核心；混合反代时只依赖对应前端核心。
默认静态首页可用，旧无站点规格保留 `data/static/index.html` 优先行为。
5A.1 已开放已有 Nginx TLS/fallback 入口的默认页、静态目录和 302 事务管理；
静态内容随候选、备份、安装与失败/信号恢复一致处理，旧无静态快照保留当前目录。
生产发布只接受 root 所有、不可外部写入的独立公开资源目录，拒绝受管/秘密路径、
链接、硬链接、特殊文件及可识别私钥；不能据此证明内容无任何凭据。
5A.2 提供逐入口 ALPN 配置诊断、推荐修复及三种持久化顺序，核心与 URI 同序；
专项仅容许选中入站 ALPN 漂移，不覆盖其它账号、路由、fallback、Nginx 或编排。
真实 Nginx PROXY HTTP/2 与隔离 amd64 Xray ALPN 协商已验，公网及原生双架构仍待验；
5A.3a/5A.3b 已提供 standalone/webroot HTTP-01 的本地事务底座；公网 CA、
真实宿主生命周期及原生双架构仍待验，组合管理状态保持 `deferred`。
4A.9 允许独立 27/29 复用自身 fallback 发布 HTTPS 订阅，HTTP/1.1 与 HTTP/2 后端共用 token 路由；宿主集成、sing-box fallback 与完整管理仍拒绝。
本阶段真实客户端、HTTP/1.1/HTTP/2 回落和恢复验收已通过；Docker Linux 定向回归约 `109.543` 秒，
真实 amd64 27/29 及旧 22/24/25 顺序验收约 `277` 秒，静态 ShellCheck、Schema `4` 正例/`50` 反例
和 phase3 矩阵检查通过。公网宿主入口、原生 arm64、真实 DNS/整机重启及可信发布仍未验。
Nginx 与核心端 TLS 轮换底座及当前矩阵所列基础协议已交付；完整管理尚未交付，
协议的 `management_status` 继续为 `deferred`。
Fail2ban 关联 WS 的增删与通用端口编辑暂冻结；5C.6d 仅提供单直接 WS 21、
单集成和单保护端口的专项联动，实际迁移验收见实施计划。真实签名发布、业务镜像及
双架构客户端连通仍待验，不能由工具容器回归推断完成。

4A.7/4A.9 将 HTTPS 订阅发布限定扩展到至少一个现有 Nginx TLS `21–25` 或 Xray fallback `27/29` 入口，
复用同域受管 TLS、Nginx 和 subscription 服务；未包含 `21` 的启用规格要求
`x-padm-subscription-nginx-tls`；含 `27/29` 的发布另需 `x-padm-subscription-fallback-tls`，关闭发布的旧子集保持兼容。
分享组 URL 使用 `core.protocols` 中首个适用入口的实际公开端口，省略 `443`；
Reality 共存选中的 website 入口使用公开 `443`。首配 `12–17` 接入发布提问，
仅删除最后一个适用入口时关闭发布。22–25 的主/组 HTTPS、严格 TLS 及双族 TCP/UDP
已通过隔离 amd64 验收；变量代理补齐 Docker DNS 解析，同名 gRPC 服务不遮蔽 token。
不增加独立发布域名、证书或服务，
其它核心端 TLS 协议仍不能单独发布，完整管理继续按原边界。
4A.8 增加 `subscription content/links --base` 和菜单 `11 → 10/11`：
本地主订阅复用节点生成器，不依赖分享组或启用发布；HTTPS 链接沿用实际公开端口及发布门禁。
5A.1d–5A.1e 将受管模板扩展到已有 sing-box `23`，并复用原生 renderer 接入可选站名；
仅渲染公开内容，不新增规格字段或放宽模板资源校验。

机器可读状态由 [`docker/contracts/features.json`](https://github.com/neil1123-vip/padm/blob/main/docker/contracts/features.json) 记录。

- `protocols[]` 记录公开协议 ID、配置运行状态、管理状态、核心、profile、`transport`、`udp_support` 和原因。
- `features` 保留旧的兼容状态子集；同名值必须与 `feature_matrix` 一致。
- `feature_matrix` 记录完整功能状态、原生菜单入口、Docker profile、宿主权限、前置条件和原因。

## 主菜单对照

| 原生菜单 | Docker 当前状态 | 已覆盖 | 尚未覆盖或边界 |
| --- | --- | --- | --- |
| 安装与重装 | 协议管理 `supported`，环境验收另列 | `install`、可信发布输入 `release`、交互首配 `setup`、`reinstall`、`edit`、`configure`、候选校验及恢复 | 支持 16 个协议的完整原始 spec、多入口与主副核心、增量新增、复制/删除、字段编辑和保身份重建；3D.26 增加 Nginx 受限修复。完整重装撤销旧分享身份并保留累计，TLS 域名迁移与 ACME 续期登记保持独立；公网、arm64 和完整宿主验收另列。 |
| 订阅与用户 | `supported` + `host-integrated` + `deferred` | 有条件的订阅发布、流量采集/额度、v3 独立账号与双核心认证/统计、账号/分享组及业务备份恢复；单 Peer 迁移、v2 多被控管理、手动/自动同步及限定新身份灾备 | HTTPS 发布复用至少一个 `21–25/27/29` 及同域受管 TLS；正式 3.42.3 原生账号与业务恢复已验，隔离 amd64 双/三节点业务及自动同步已验。6A.46 补齐正式 `.7` 本地完整独立内核双机的 amd64/IPv4/单 Peer 角色/WG 新机恢复及新身份/rebind、原日历自主同步和业务计量；公网多机、arm64/IPv6、多 Peer 新机灾备与适用重启仍缺。固定 B 单 Xray WS 恢复不替代这些证据。独立发布域名/证书、v2 关联迁移和控制面 Fail2ban 是明确边界，不追加为开发项。 |
| 协议与入口 | 配置运行与管理工作流 `supported` | 16 个公开协议的新增、编辑、复制、删除、保身份重建、分享和失败恢复，以及账号/额度与各协议专项管理；Reality ML-DSA-65、受限 Nginx 修复见 3D.26，有限 443 共存及 2/21/22/23/24/25 CDN 覆盖沿用原边界 | 各协议核心限制见逐项表。WS Fail2ban 只冻结受保护来源，保护端口迁移走 5C.6d；Hy2/TUIC 范围限单 sing-box、单个双族入口和手动监督。公网、arm64、宿主生命周期、其它 CDN 和完整内部路由验收不由管理状态证明。 |
| 站点与证书 | 部分 `supported`，其余 `deferred` | TLS、ACME、默认页/静态/302、三主题、Hysteria2 local 及逐入口 ALPN 事务；正式 webroot/standalone/ALPN 公网签发、消费失败回滚及固定组合的站点/ALPN 13 阶段已有证据 | 自然到期续期、原生 arm64/公网 IPv6 及当前版本其它适用组合仍待验；旧版本限定通过不等于全版本/全组合通过。域名迁移不迁移旧续期登记，ACME 自然续期门槛只计一次。 |
| 路由与访问控制 | `host-integrated` + `deferred` | WireGuard、TUN/TProxy 宿主集成；两核心 SOCKS5 TCP、DNS/hosts、Direct/Block、IP/CIDR、BT、CN 预设、IPv6/WARP 及名单/上游/模式管理；Xray HTTP 中继；固定原生 IPv4 路由、HTTP 中继、UDP 别名及限定真实重启已有证据 | WARP 真实账号/公网出口、原生 arm64/公网 IPv6、原生多机及适用透明生命周期仍缺。固定核心的 SOCKS UDP/Xray 解析后阻断继续拒绝；不追加任意国家向导、预测最终流量的语义引擎或任意目的转发。路由/内部 206、端口/内部 207 分别共用证据与未决条件。 |
| 核心与服务 | `supported` + `deferred` | 基础状态、启动、停止、重启、日志、更新、回滚、配置校验、可信候选核心试跑与升级风险扫描、Xray Geo 状态/更新/每日任务 | 评估要求受管 spec；预发布须有匹配的可信发布资产，不现场构建；Geo 的本地合同及真实 amd64 解析/权限已验收，真实上游、生产重建、宿主调度和双架构生命周期另验；当前不是原生全部生命周期管理。 |
| 系统与脚本 | `supported` + `host-integrated` + `unsupported` | `padm-docker update`、Fail2ban 宿主集成 | BBR/网络优化不由 Docker 修改宿主内核；Fail2ban 需 `net-fail2ban`。 |
| 高级与危险操作 | `supported` + `deferred` | 受管卸载、移除镜像、显式 purge；有限 VLESS Encryption 实验开关 | 实验限 schema 3 Xray Reality Vision/XHTTP；固定客户端组合之外与完整验收仍待补。 |

维护菜单 `18 → 8/9` 的灾备预览/应用支持默认发布或自备匹配的 manifest、
Sigstore bundle、control-bundle；逐字段取消或 EOF 不执行恢复，应用保留原确认。
这只补齐菜单与现有 CLI 的资产输入，恢复范围仍以 6A 专项限制为准。

## 公网协议

协议 ID 与原生 [`shell/core/protocols.sh`](https://github.com/neil1123-vip/padm/blob/main/shell/core/protocols.sh) 的
`category=node` 注册表保持一致。Docker 当前只接受配置运行状态为 `supported`
且核心匹配的协议；管理状态独立记录，不能由运行状态推断。

| ID | 能力 | 原生入口 | 配置运行状态 | 管理状态 | 核心 | Compose profile | 网络/监听 | 原因 |
| ---: | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | VLESS Reality Vision | 安装与重装；协议与入口 -> REALITY 管理 | `supported` | `supported` | Xray / sing-box | `core-xray` / `core-sing-box` | bridge / TCP | v3 支持首配、增量新增、编辑、跨核心复制/删除、保身份重建与分享；账号/额度、目标站、Reality 参数及有限 443 共存沿用现有事务。Xray ML-DSA-65 生成/复用、配对校验和 `pqv` 分享见 3D.26；sing-box 拒绝该字段，公网与 arm64 验收另列。 |
| 2 | VLESS Reality XHTTP | 协议与入口 -> XHTTP 管理 | `supported` | `supported` | Xray | `core-xray` | bridge / TCP | v3 支持首配、增量新增、编辑、同核复制/删除、保身份重建与分享；五种预设、XMUX 连接数或每连接并发限制见 [XHTTP 与 CDN](protocols.md#xhttp-与-cdn)。Padding、首部、packet/stream limits、模式/路径/Host/高级参数及推荐恢复见 3D.4–3D.10。客户端请求首部、同入口下行端口和独立下行设置见 3D.20–3D.22；复制/派生只清除新入口下行绑定。多连接 CDN 上行覆盖保留下行地址，外部前置须回到同一 handler/认证，不自动建设 TLS/H3/CDN；Xray ML-DSA-65 和同身份下行分享见 3D.26。公网前置、宿主/arm64 和性能收益仍待验。 |
| 3 | Hysteria2 | 协议与入口 -> Hysteria2 管理 | `supported` | `supported` | sing-box | `core-sing-box` | bridge / UDP | v3 支持首配、增量新增、编辑、复制/删除、保身份重建与分享，账号/额度、TLS 轮换和域名迁移复用现有事务。3D.8–3D.9 提供 BBR/Brutal、Salamander/Gecko 和伪装专项；local 先发布受管只读静态网页且无混淆，Gecko 不开放包长参数。端口范围限单 sing-box、单个双族入口、内部监督手动管理，不承诺崩溃或开机自动恢复；5C.9f–5C.9g 已验固定 Mihomo 原范围 URI 导入，公网和 arm64 验收另列。 |
| 4 | AnyTLS | 安装与重装 -> 自定义安装 | `supported` | `supported` | sing-box | `core-sing-box` | bridge / TCP | v3 支持首配、增量新增、编辑、同核复制/删除、保身份重建与分享；受管 TLS 轮换和域名专项迁移、独立账号/额度与分享组已交付。纯 AnyTLS 使用本地分享，HTTPS 订阅需同域 Nginx TLS 入口；宿主集成组合仍拒绝，公网和 arm64 验收另列。 |
| 5 | NaiveProxy | 安装与重装 -> TLS 指纹抗性 | `supported` | `supported` | sing-box | `core-sing-box` | bridge / TCP | v3 支持首配、增量新增、编辑、同核复制/删除、保身份重建与原生 URI；入口与 TLS 同域，支持 TLS 轮换和域名专项迁移、独立账号/额度与分享组。仅 TCP，QUIC 和独立 IP/SNI 覆盖仍拒绝；HTTPS 订阅需同域 Nginx TLS 入口，公网和 arm64 验收另列。 |
| 21 | VLESS WS TLS | 安装与重装 -> 自定义安装 / 传统 TLS 兼容安装 | `supported` | `supported` | Xray | `core-xray` / `nginx` | bridge / TCP + Nginx | v3 增删改、复制、保身份重建与分享；TLS 轮换/迁移、账号/额度和 Nginx 受限修复已交付。WS Fail2ban 仅冻结受保护来源，未保护 21 可增删与改端口；保护端口迁移使用 5C.6d 专项，修复须先停防护；公网与 arm64 验收另列。 |
| 22 | VMess WS TLS | 安装与重装 -> 自定义安装 | `supported` | `supported` | Xray | `core-xray` / `nginx` | bridge / TCP + Nginx | v3 增删改、同核复制、保身份重建及 `vmess://` 分享，固定 `alterId=0`；TLS 轮换/迁移、账号/额度和 Nginx 受限修复已交付。4A.7 自身同域发布有隔离 amd64 实测；宿主集成组合拒绝，公网与 arm64 验收另列。 |
| 23 | VMess HTTPUpgrade TLS | 安装与重装 -> 自定义安装 | `supported` | `supported` | Xray / sing-box | `core-xray` / `core-sing-box` / `nginx` | bridge / TCP + Nginx | v3 两核心增删改、跨核心复制、保身份重建及分享，固定 `alterId=0`；TLS 轮换/迁移、账号/额度和 Nginx 受限修复已交付。4A.7 含纯 sing-box 自身同域发布有隔离 amd64 实测；宿主集成组合拒绝，公网与 arm64 验收另列。 |
| 24 | VLESS gRPC TLS | 安装与重装 -> 自定义安装 | `supported` | `supported` | Xray | `core-xray` / `nginx` | bridge / TCP + Nginx | v3 增删改、同核复制、保身份重建及 `vless://` 分享；Nginx HTTP/2 反代、TLS 轮换/迁移、账号/额度和受限修复已交付。4A.7 自身同域发布有隔离 amd64 实测；宿主集成组合拒绝，公网与 arm64 验收另列。 |
| 25 | Trojan gRPC TLS | 安装与重装 -> 自定义安装 | `supported` | `supported` | Xray | `core-xray` / `nginx` | bridge / TCP + Nginx | v3 增删改、同核复制、保身份重建及 `trojan://` 分享；Nginx HTTP/2 反代、TLS 轮换/迁移、账号/额度和受限修复已交付。4A.7 自身同域发布有隔离 amd64 实测；宿主集成组合拒绝，公网与 arm64 验收另列。 |
| 26 | VLESS Reality gRPC | 安装与重装 -> 自定义安装 | `supported` | `supported` | Xray / sing-box | `core-xray` / `core-sing-box` | bridge / TCP | v3 增删改、service name、跨核心复制、保身份重建及分享；账号/额度、目标站及 Reality 参数管理沿用现有事务。Xray ML-DSA-65 生成/复用、配对校验和 `pqv` 分享见 3D.26；sing-box 拒绝该字段，443 共存不适用，公网与 arm64 验收另列。 |
| 27 | VLESS TCP TLS Vision | 安装与重装 -> 自定义安装 / 传统 TLS 兼容安装 | `supported` | `supported` | Xray | `core-xray` / `nginx` | bridge / TCP + fallback | v3 增删改、同核复制、保身份重建及 URI；Xray TLS/Vision 与 PROXY v1 HTTP/1.1、HTTP/2 回落，账号/额度、TLS 轮换/迁移、默认页/静态/302、ALPN 和 Nginx 受限修复已交付；宿主集成拒绝，公网与 arm64 验收另列。 |
| 28 | Trojan TCP TLS direct | 安装与重装 -> 自定义安装 | `supported` | `supported` | Xray / sing-box | `core-xray` / `core-sing-box` | bridge / TCP | v3 两核首配、增量新增、编辑、跨核心复制/删除、保身份重建及 URI；TLS 轮换和域名专项迁移、独立账号/额度与分享组已交付。HTTPS 订阅需同域 Nginx TLS 入口；fallback 使用独立协议 29，宿主集成组合仍拒绝，公网和 arm64 验收另列。 |
| 29 | Trojan TCP TLS fallback | 安装与重装 -> 自定义安装 / 传统 TLS 兼容安装 | `supported` | `supported` | Xray | `core-xray` / `nginx` | bridge / TCP + fallback | v3 增删改、同核复制、保身份重建及 URI；Trojan 直接终止 TLS，PROXY v1 HTTP/1.1、HTTP/2 回落，无额外 VLESS 前端。账号/额度、TLS 轮换/迁移、默认页/静态/302、ALPN 和 Nginx 受限修复已交付；宿主集成拒绝，公网与 arm64 验收另列。 |
| 30 | Shadowsocks | 安装与重装 -> 自定义安装 | `supported` | `supported` | sing-box | `core-sing-box` | bridge / TCP + UDP | v3 SS2022 AES-128 多用户首配、增量新增、编辑、同核复制/删除、保身份重建与 SIP002 链接；同 UUID 已有 SS 保留原密钥。3D.24/25 轮换选中入口自用/服务器密钥，保持其它字段及账号；专项、amd64 双栈实链路及固定 Mihomo 原生公网 IPv4 TCP 轮换已验。无需 TLS，独立账号/额度和分享组已交付；HTTPS 订阅需同域 Nginx TLS 入口，宿主集成组合仍拒绝，arm64 等验收另列。 |
| 31 | TUIC | 协议与入口 -> Tuic 管理 | `supported` | `supported` | sing-box | `core-sing-box` | bridge / UDP | v3 首配、增量新增、编辑、同核复制/删除、保身份重建与 URI；3D.8 提供拥塞/认证超时/心跳/0-RTT 专项及推荐恢复，独立账号/额度、分享组、TLS 轮换和域名迁移复用现有事务。5C.9d 的监督范围 DNAT 和活动单端口分享限单 sing-box、单个双族入口，5C.9f 已验固定 Mihomo 首尾 URI 导入；不宣称客户端自动换端口或崩溃/开机自动恢复，宿主集成组合仍拒绝，公网和 arm64 验收另列。 |
| 32 | VLESS XHTTP TLS | 安装与重装 -> 自定义安装；协议与入口 -> XHTTP 管理 | `supported` | `supported` | Xray | `core-xray` / `nginx` | bridge / TCP + Nginx | v3 由 Nginx 终止受管 TLS 和 HTTP/2，将专用路径转给内部 Xray。支持首配、编辑、同核复制/删除、站点、HTTPS 订阅、分享组、CDN 连接地址、XMUX 和独立下行。要求 `x-padm-xhttp-front`。外部 CDN、DNS 和边缘证书由用户管理。 |

### 内部服务端能力

原生协议注册表另含内部 ID `201..207`。这些能力不是公网节点，但属于路由、
中继和访问控制菜单，不能从对照范围中漏掉。

| ID | 能力 | 原生入口 | Docker 状态 | Docker 边界 |
| ---: | --- | --- | --- | --- |
| 201 | Socks 中继 | 路由与访问控制 -> 分流工具 | `deferred` | TCP 出站归 `routing-tools`；固定 sing-box 活动 UDP 关联可被未认证来源借用，Xray 许可不随控制关闭撤销，host-network 不能修复。保持拒绝、不降为 TCP-only；仅在相关固定核心行为变化并重证完整鉴权后重新评估，不列为当前开发项。 |
| 202 | HTTP 中继 | 路由与访问控制 -> 分流工具 | `deferred` | Xray 私有认证 HTTP/CONNECT、真实来源规则、管理和回滚已交付；隔离 amd64 双栈及原生外部 IPv4 三目标严格 TLS/200、407/来源拒绝通过。公网 IPv6、arm64 及当前版本尚未覆盖的适用生命周期仍待验；sing-box 来源头绕过继续明确拒绝。 |
| 203 | WireGuard | 订阅与用户 / 路由与访问控制 | `host-integrated` | `net-wireguard`、host network、`NET_ADMIN`。 |
| 204 | TUN | 路由与访问控制 | `host-integrated` | 菜单 17→44 和 CLI 启用/关闭/规格状态；单 sing-box/单 Reality/IPv4，无其它宿主集成。固定接口和地址，host network、root、`NET_ADMIN`、`/dev/net/tun`；全局 IPv4 TCP/UDP，IPv6 拒绝。审计完整归属、正常停止及基线恢复后清证据；漂移或异常退出保留现场。 |
| 205 | Redirect/TProxy | 路由与访问控制 | `host-integrated` | `net-transparent`、host network、`NET_ADMIN`。 |
| 206 | DNS/Direct/Block | 路由与访问控制 -> DNS/hosts | `deferred` | 两核心 DNS/hosts、Direct/Block、IP/CIDR、BT、CN 预设和名单/上游管理已交付；sing-box 解析后阻断及 WARP/IPv6 组合有能力门禁。与 `routing-tools` 共用正式 3.41.6 原生 IPv4、DNS 拒绝回退及合并重启证据；WARP 账号/公网出口、arm64/IPv6 仍缺。Xray 固定反例继续拒绝，不追加任意国家或最终流量语义引擎。 |
| 207 | Tunnel/dokodemo-door | 路由与访问控制 -> 访问控制 | `deferred` | 额外 Compose 发布端口、逐入口默认分享及别名原位修改已交付，复用认证/统计和 TLS/SNI。与 `entry-port-management` 共用 SS2022 公网 IPv4 别名/删除及路由/UDP 合并真实重启证据；原生 arm64/IPv6 和其它适用组合仍待验，不做任意目的转发。 |

## 功能和宿主边界

TUN/TProxy/Redirect 的透明核心保留 `cap_drop: ALL`，仅授予 `NET_ADMIN`、
`NET_BIND_SERVICE`、`DAC_OVERRIDE`；网络检查 helper 仍仅 `NET_ADMIN`，
普通核心不增权。低端口能力用于宿主监听和透明 UDP 原目的端口回包，
不放宽私密材料权限。旧透明控制包须先停用透明集成，再更新并重新启用；
新控制器在停服前拒绝缺少三能力合同的包，历史备份可读不代表可直接恢复运行。
权限修复已通过实流量矩阵，升级保护已通过同源码 TUN 与 Phase 6 定向补验，
支持状态保持原值。

| 功能键 | 原生入口 | Docker 状态 | Profile | 网络/权限边界 | 当前说明 |
| --- | --- | --- | --- | --- | --- |
| `nginx` | 站点与证书 -> 传统 TLS fallback | `supported` | `nginx` | bridge | 独立 Nginx 容器，承载 WS/HTTPUpgrade/gRPC 反代与传统 TLS fallback 的 PROXY v1 HTTP/1.1、HTTP/2 后端；默认页、静态目录、302 与传统 TLS ALPN 经菜单/CLI 事务管理。 |
| `tls-files` | 站点与证书 -> 本机 TLS 证书 | `supported` | `nginx` / `acme` | bridge | 菜单/CLI 校验、导入轮换和只读挂载；Nginx 与 Xray/sing-box 逐消费者校验、重载/重建及健康失败恢复旧证书。核心端仅交付受管 TLS 文件底座，不代表新增协议或完整管理。 |
| `acme-dns` | 站点与证书 -> 本机 TLS 证书 | `supported` | `acme` | bridge + 宿主 CLI 调度 | 菜单/CLI DNS-01 issue/renew 及自动续期启停/状态；root 私有输入、唯一 systemd/cron 任务、部署锁和候选账户/证书事务；未到期跳过，更新/回滚保留最新输入，卸载只撤销受管任务。 |
| `subscription` | 订阅与用户 -> HTTPS 订阅发布（`2 → 6`） | `supported` | `nginx` / `subscription` | bridge | 4A.7/4A.9 复用至少一个 `21–25/27/29` 入口及同域受管 TLS，含纯 sing-box `23`；无 `21` 需 `x-padm-subscription-nginx-tls`，含 fallback 发布另需 `x-padm-subscription-fallback-tls`。HTTP/1.1 与 HTTP/2 后端共用 token 路由。菜单及 `subscription publish` 可查看状态和启停，保留账号、分享组与 token；分享 URL 按首个适用入口的实际公开端口。独立域名/证书发布与 H3 未迁移，27/29 新范围验收见 4A.9。 |
| `subscription-traffic` | 订阅与用户 -> 流量与额度（`2 → 3`） | `supported` | 核心 profile | 宿主 CLI | 定时采集以及 show/collect/limit/reset；查看不隐式采集，额度 `0` 表示不限额，设置/重置各确认一次，重置保留额度。沿用 CLI 采样与失败副作用；自用按原 UUID、独立账号按稳定 ID 共享跨核心累计与额度，凭据轮换和恢复不回退累计。 |
| `subscription-users` | 订阅与用户 -> 用户和分享订阅 | `supported` | 核心、订阅 | bridge | 4A.1–4A.4 账号底座、账号 CLI/菜单事务、独立 token 分享组及业务备份恢复已交付；账号/入口筛选、启停/轮换、纯内容与 HTTPS 链接，账号/组/额度/累计 merge/replace 恢复均复用候选事务，轮换与恢复不回退最新累计。4A.2a 凭据不进外部 argv，修复首次 SS 关联生成与迁移入口选择；已有账号须显式设置新增入口授权。CDN/H3 与完整多服务器工作流按独立功能边界验收。 |
| `subscription-multiserver` | 订阅与用户 -> 主控/被控、多服务器同步 | `deferred` | 订阅、WireGuard | host | 4C.1–4C.14 的私网 API、单 Peer 迁移、v2 多被控逐节点管理、自动同步和隔离 amd64 双/三节点业务已验；6A.19/6A.23 支持隔离旧主控后的 v1/v2 新身份空目标恢复并撤权/rebind。6A.38–6A.41 补齐正式 `.7` 本地完整独立内核双机的单 Peer 自主增删、启用态真实重启、固定地址密钥/端口迁移，以及关联改址撤权、新邀请恢复、原日历自主修改传播、业务与累计；6A.41 的 source-check rc 15 保留失败。6A.44 的预加载 helper 与 6A.45 的完整 Peer CLI 预热条件分别补齐固定本地 server fresh 见证；后者当前 nonce 完整 Peer CLI/主控均 rc 0，首轮准备失败保留且锁 owner 未查无归因，30 秒窗不变，防护和原失败同因未证。6A.46 补齐固定本地 amd64/IPv4/单 Peer 新机角色/WG 恢复、新控制身份/rebind、原日历自主传播及 TLS/计量；恢复联网，仅独验断网。公网多机、arm64/IPv6、多 Peer 新主机灾备及适用重启仍缺，固定 B 单 Xray WS 恢复不替代这些证据。v2 关联地址/密钥迁移、控制面 Fail2ban 明确拒绝，不新增为开发项；灾备及网络门槛分别归 `interactive-menu`、`wireguard`。 |
| `acme-webroot` | 站点与证书 -> 传统 TLS fallback | `deferred` | `acme` / `nginx` | bridge | 菜单/CLI、稳定只读挑战根、ops 独占 `active/`、不停 Nginx 和失败恢复已交付。Debian 13 amd64 正式公网签发/在线换证、3.41.4 消费失败全链回滚已验；自然到期续期、原生 arm64/公网 IPv6 和当前版本其它适用生命周期仍缺。自然续期与 `acme-standalone` 共用门槛，旧版本通过不外推当前全组合。 |
| `acme-standalone` | 站点与证书 -> 本机 TLS 证书 | `deferred` | `acme` | 宿主预检 + bridge | HTTP-01/TLS-ALPN-01 菜单/CLI、自动续期及原拥有者暂停/恢复已交付。原生正式公网签发、standalone/ALPN 消费失败回滚、同张新证书在线往返，以及 3.41.5 单次 fresh ALPN 完整链通过；自然续期、arm64/公网 IPv6 与当前其它适用生命周期仍缺。fresh 申请/强制到期不是自然续期，Fail2ban Nginx 自监听停启仍拒绝。 |
| `site-static-redirect-alpn` | 站点与证书 -> fallback 站点、302、ALPN | `deferred` | `nginx` / `core-sing-box` | bridge | 站点/三主题/特殊站名/302、Hy2 local 和 ALPN 事务已交付；隔离 amd64 双栈与 sing-box 23 发布共存已验。正式 3.41.5 在 Debian 13 amd64/bridge/公网 IPv4、固定 Mihomo 的 13 阶段取得 57 正/35 拒绝并恢复。arm64/公网 IPv6、其它适用组合及当前版本生命周期仍缺；ACME 归独立条目。 |
| `reality-target-management` | 协议与入口 -> REALITY 管理 -> 目标站管理 | `supported` | 核心 profile | 宿主 CLI | 对齐原生 8 项管理及首配候选检测/手动输入；检测 TLS/PQC/ASN/证书链、刷新库、网段/同 ASN 抽样扫描、A 级筛选分页与逐入口切换、host[:port]/独立 SNI、黑名单；扫描进度和部分结果处理共用原生，B/C 手动告警，全部地址按最差评分及 CDN 风险判定，缓存切换重新复测，Docker 私密状态与事务恢复独立于原生。 |
| `reality-parameter-management` | 协议与入口 -> REALITY 管理 -> 重新生成参数 | `supported` | 核心 profile | 宿主 CLI | 菜单/CLI 按入口重生成密钥对和 short ID，派生校验、候选确认和失败恢复；账号、目标、其它入口及额度保持，链接和已启用发布同步更新。 |
| `reality-coexistence` | 协议与入口 -> REALITY 管理 -> 443 共存分流 | `deferred` | `core-xray` / `nginx` / `nginx-stream` | 宿主 CLI | 受管 TLS、桥接可达宿主网站或 host 回环网站与 Xray Vision/XHTTP 的有限共存已交付；原生固定 amd64 三拓扑恢复、受管 bridge 公网正反例和六点实际重启已有证据。arm64/公网 IPv6、其它组合及当前版本尚未覆盖的适用生命周期仍缺；网站证书/内容归原维护方，旧 reset/超时根因未定不因后续通过关闭。 |
| `entry-port-management` | 协议与入口 -> 入口端口管理 | `deferred` | 核心 | bridge | 多入口/别名增删、原位修改、默认分享及内部端口专项已交付。正式 3.41.6 的固定 Mihomo/amd64/bridge/公网 IPv4 SS 默认别名/删除/基口恢复与路由/UDP 合并重启已验，和内部 207 共用。arm64/公网 IPv6、其它组合及当前源码生命周期仍缺。额外端口别名保持原宿主组合拒绝；活动 WS 防护下未保护入口的基础增删改按 3D.26 放行。Hy2/TUIC 单 sing-box、单个双族入口及手动监督不承诺客户端自动换端口或崩溃/开机恢复。 |
| `cdn-entry-management` | 协议与入口 -> CDN 入口管理 | `deferred` | `subscription` | bridge | 协议 2/21/22/23/24/25 的地址覆盖、状态/设置/清除及链接/订阅投影已交付，Reality/SNI/Host/路径/serviceName/认证保持，沿用对应 marker。原生固定 amd64 Cloudflare WS 地址/SNI/Host 公网正反例已验；XHTTP/h3、gRPC 供应商透传及 arm64/IPv6、当前版本其它适用组合仍缺。H3 只有使用说明，不新增开关、其它协议或自动建设外部 TLS/H3 拓扑。 |
| `fail2ban` | 系统与脚本 -> Fail2ban 防护 | `host-integrated` | `net-fail2ban` / `net-fail2ban-control` / `net-fail2ban-ssh` | host + `NET_ADMIN` | WS DOCKER-USER、控制面 INPUT 与专用 SSH INPUT 的独立 owner 和菜单/CLI；SSH/control 不共存。5C.6d 单 WS 保护端口专项已验实际双栈封禁、端口迁移、SQLite 保留、来源/健康失败恢复与旧规则清理，新旧端口均需 fresh 来源，别名、Reality stream 和其它集成拒绝；WS 日志组为 `0:10001`，权限不放宽。控制认证日志支持菜单/CLI 每小时轮转检查，默认关闭、本机私有登记、同锁与旧 bundle 门禁；线上 auto 入口及隔离 amd64 原始每小时 :19 cron 自主触发、实际归档/续写/停用已验，systemd 实际定时触发待验。SSH 限原生 root systemd/cgroup v2、无存量会话且禁止 reload 的单 service/单显式监听，只消费启动后的可信密码失败。transient collector、只读日志/10 秒 guard、启停/状态/单 IP 解封已接，来源失效自动停 jail/精确清理，禁自动重启和恢复旧封禁；SSH 启用时 update/rollback/业务恢复拒绝，先受管停用。隔离 amd64 OpenSSH 10/Fail2ban 1.1 实际启停、封禁、连接 DROP、解封和来源失效清理已验；原生宿主/arm64/公网/重启卸载及完整管理仍待验收。 |
| `wireguard` | 订阅与用户 / 路由与访问控制 | `host-integrated` | `net-wireguard` | host + `NET_ADMIN` | 接口由宿主内核拥有。4C.7 接入控制连接菜单 `18` 及 `wireguard status/prepare/peer/start/stop`，仅支持 RFC1918 IPv4 `/32` 单 Peer，已通过定向及隔离 amd64 真实 CLI 验收；6A.35 补齐原生双机固定 Debian 13/amd64/IPv4 的准备、配对、首次启用、停启、加密传输与原规格恢复，清场含精确手工删除材料。6A.38–6A.41 补齐正式 `.7` 本地完整独立内核双机的控制自主增删、单 Peer 启用态真实重启、原容器自然恢复、固定地址密钥/端口迁移，以及关联改址撤权、新邀请恢复、原日历自主修改传播及加密/业务/累计；6A.42 补齐真实 bind 失败恢复，6A.44 的预加载 helper 与 6A.45 的完整 Peer CLI 预热条件分别补齐固定本地 server fresh 见证。旧 rc 15 及首轮准备失败保留，后者锁 owner 未查无归因；防护及原失败同因未证，30 秒窗不变。6A.46 补齐固定本地 amd64/IPv4/单 Peer 新机角色/WG 恢复，WG 身份/密钥/地址保持，新控制身份/rebind 后原日历自主同步及业务计量通过；恢复联网，仅独验断网。公网多机、arm64/IPv6、其它迁移故障、多 Peer 重启/灾备仍待验，完整管理状态不升级。 |
| `tun` | 路由与访问控制 -> TUN | `host-integrated` | `net-transparent` | host + `NET_ADMIN` + `NET_BIND_SERVICE` + `DAC_OVERRIDE` + `/dev/net/tun` | 显式启用透明代理设备。 |
| `tproxy` | 路由与访问控制 -> Redirect/TProxy | `host-integrated` | `net-transparent` | host + `NET_ADMIN` | 菜单 17→43 和 CLI 管理单 Xray/sing-box Reality，IPv4/IPv6/双栈 PREROUTING TCP/UDP。OUTPUT 默认关闭，可选 UID 或包含 root 的全主机主动 TCP/UDP；互斥、省略保留，关闭保留 PREROUTING。全主机核心 0:10001，GID 10001、LOCAL/REPLY 绕过；实际核心身份与两族两链均须核验。漂移或缺关键绕过保留现场；旧 schema 2/3/4 兼容，全主机 schema 5 和共享 marker。拒绝其它宿主集成；原生宿主/arm64/公网/重启/完整卸载及完整管理待验。 |
| `redirect` | 路由与访问控制 -> Redirect/TProxy | `host-integrated` | `net-transparent` | host + `NET_ADMIN` | 菜单 17→47 和 CLI 管理单 Xray/sing-box Reality 1/2/26，同核心多入口；三族 PREROUTING，OUTPUT 可选 UID 或全主机主动 TCP，UDP 保持原路由。默认关闭、互斥、省略保留；全主机包含 root，核心 0:10001，GID 10001、LOCAL/REPLY 绕过，实际身份须核验。schema 1 兼容，全主机 schema 2 和共享 marker。两族两链先完整审计再精确撤销，漂移保留现场；拒绝其它宿主集成或副核心。原生宿主/arm64/公网/重启/完整卸载及完整管理待验。 |
| `routing-tools` | 路由与访问控制 -> WARP/IPv6/Socks5/DNS/BT/访问控制 | `deferred` | 核心 | bridge | 两核心 SOCKS5 TCP、DNS/hosts、Direct/Block、IP/CIDR、BT、CN、IPv6/WARP 及名单/上游/模式管理已交付。正式 3.41.6 原生 amd64 公网 IPv4 路由、pure 发布共存、DNS 拒绝回退及 sing-box 路由/UDP 合并重启已验。正式 3.44.7 双核心使用真实 WARP Peer，通过全局 IPv4、全局 IPv6 和选择性 IPv4 公网 HTTPS。跨路径稳定性及其它适用公网 IPv6、故障恢复组合待验。固定核心 SOCKS UDP/Xray 解析后阻断继续拒绝，任意国家及最终流量语义引擎不在范围。路由证据归此行，内部 206 不重复计数。 |
| `internal-201-socks-relay` | 路由与访问控制 -> Socks 中继 | `deferred` | 核心 | bridge | 固定 sing-box 活动 UDP 关联可被未认证来源借用、Xray 26.3.27 许可不随控制关闭撤销的反例已证；host-network 不能修复。保持拒绝、不降为 TCP-only；相关核心行为变化并重证发布/真实来源/会话鉴权/关闭撤销后才重新评估，不列当前开发项。TCP 出站归 `routing-tools`。 |
| `internal-202-http-relay` | 路由与访问控制 -> HTTP 中继 | `deferred` | `core-xray` | bridge | Xray 认证 HTTP/CONNECT、来源白名单、交互管理及候选回滚已交付；专属直连且不计业务额度，隔离 amd64 双栈与真实来源已验。原生外部 IPv4 三 HTTPS 目标严格 TLS/200、407 与来源拒绝通过；公网 IPv6、arm64 及当前版本尚未覆盖的适用生命周期仍缺。sing-box 来源头覆盖继续拒绝，不扩为跨核心开发；202 不作为公开节点协议。 |
| `internal-203-wireguard` | 订阅与用户 / 路由 -> WireGuard | `host-integrated` | `net-wireguard` | host + `NET_ADMIN` | 接口由宿主内核拥有；4C.3a 核验真实归属后预检/健康/撤销，活动旧式标记需先正常停止旧容器。4C.7 受限单 Peer 准备与启停入口通过定向、隔离 amd64 及 6A.35 原生双机固定组合正式 CLI 闭环；与 `wireguard` 共用证据和未决范围，不新增运行机制。 |
| `internal-204-tun` | 路由与访问控制 -> TUN | `host-integrated` | `net-transparent` | host + `NET_ADMIN` + `/dev/net/tun` | 5C.2c 菜单 17→44 与 CLI 启用/关闭/状态；限单 sing-box、单 Reality、IPv4、无其它宿主集成。全局 IPv4 TCP/UDP，IPv6 拒绝；CID/StartedAt/netns/接口/规则/路由完整绑定，候选只读检查，正常停止且基线清净才清 state。隔离 amd64 生产启停/重启/漂移拒绝/异常退出保留现场已验；原生宿主/arm64/公网/重启/完整卸载及完整管理仍待验。 |
| `internal-205-redirect-tproxy` | 路由与访问控制 -> Redirect/TProxy | `host-integrated` | `net-transparent` | host + `NET_ADMIN` | TProxy TCP/UDP 和 Redirect TCP 的有限管理范围同上，两者互斥；完整 Redirect/TProxy 管理及宿主验收仍 deferred。 |
| `internal-206-routing-rules` | 路由与访问控制 -> DNS/Direct/Block | `deferred` | 核心 | bridge | 已交付规则与名单/上游/例外管理、sing-box 解析后阻断及 WARP/IPv6 组合；与 `routing-tools` 共用正式 3.41.6 原生 IPv4 路由/DNS 拒绝回退及真实重启证据和环境门槛。WARP 账号/出口、arm64/公网 IPv6 仍缺；Xray 固定反例拒绝，CN 预设已覆盖，不追加任意国家/最终流量语义引擎。206 不作为公开节点协议。 |
| `internal-207-access-control` | 协议与入口 -> 额外入口端口 | `deferred` | 原业务核心/Nginx | bridge | 别名增删/原位修改/默认分享、认证/统计/TLS/SNI 投影及候选回滚已交付；与 `entry-port-management` 共用正式 3.41.6 SS2022 公网 IPv4 别名/删除和路由/UDP 合并重启证据。arm64/公网 IPv6、其它组合及当前版本尚未覆盖的适用生命周期仍缺。WS/SSH Fail2ban、TUN/TProxy、host-network 拒绝边界不新增为开发项，不提供任意目的转发。 |
| `interactive-menu` | 全部主菜单 | `deferred` | 无 | 宿主 CLI | 本机代码项已随 6A.23 收口，16 个公开协议管理按 3D.26 supported。已有各菜单与私密导出/验证、同架构 v3 空目标恢复及持久中断接管；v1/v2 主控须隔离旧宿主、换全部控制身份、撤权并逐端新邀请/rebind，ACME/调度/Peer 边界保持。原生正式安装、升级回滚、公网/重启、同机灾备和账号/业务恢复已有证据；6A.29–6A.32 补齐正式 `.7` 控制入口从原 `.4` 归档在 B 固定 Debian 13/amd64/IPv4/bridge/Xray WS 443 组合的新主机恢复与单次整机重启；6A.46 另补正式 `.7` 本地完整独立内核双机的 amd64/IPv4/单 Peer 新机角色/WG 恢复及新身份/rebind、自主同步、TLS/计量。自然续期、arm64/公网 IPv6、其它核心/协议、公网多机/多 Peer 角色/WG 灾备和其它适用生命周期仍缺。专项门槛按所属条目计一次，拒绝组合不再列为待开发。 |
| `core-lifecycle` | 核心与服务 | `supported` | 核心 profile | 宿主 CLI | 基础 `status/up/down/restart/logs/update/rollback/validate` 已可用，不代表原生全部升级管理。 |
| `core-upgrade-assessment` | 核心与服务 -> Xray / sing-box 生命周期 | `supported` | 核心 profile | 宿主 CLI | 菜单第 13 项及 `assess` 复用只读风险扫描，使用可信候选镜像/配置副本执行版本检查、双核心配置试跑、Xray 严格模式与能力探针及已启用的 TLS/订阅/宿主前置检查；旧核心不启用严格解析时明确警告，不切换生产状态。要求受管 spec，预发布须提供匹配的可信发布资产；真实客户端连通另验。 |
| `geo-data` | 核心与服务 -> Xray Geo 数据 | `supported` | `core-xray` | 宿主 CLI | 菜单第 14 项与 `geo status/update/schedule/auto-update` 已交付；完整受管数据经双摘要及真实 Xray 解析校验后切换读取路径，重建前采集 Xray 流量，仅重建原本运行的 Xray，失败恢复数据/Compose/运行状态；每日 01:35 systemd/cron 任务有部署归属和锁。编辑、更新和回滚保留数据及调度登记，旧 bundle 在切换前拒绝；真实上游、生产重建、宿主调度、arm64 和整机重启另验。 |
| `script-update` | 系统与脚本 -> 更新 padm | `supported` | 无 | 宿主 CLI | `padm-docker update` 处理签名 bundle、镜像和配置事务。 |
| `network-optimization` | 系统与脚本 -> 网络优化 | `unsupported` | 无 | host | Docker 不修改宿主 BBR/fq。 |
| `uninstall` | 高级与危险操作 -> 卸载脚本 | `supported` | 无 | 宿主 CLI | 受管卸载、移除镜像和显式 purge。 |
| `vless-encryption` | 高级与危险操作 -> VLESS Encryption 实验 | `deferred` | `core-xray` | bridge | 5C.10 提供菜单 8→2、`edit --vless-encryption ID enable/disable` 及 `protocol encryption-status [ID]`，限 schema 3 Xray 协议 1/2；配置与 URI、私密配对校验、失败恢复及旧 bundle marker 门禁已接入。固定 Xray 26.3.27/Mihomo v1.19.28 的 Linux amd64 实验和正式 3.41.5 的 Debian 13 amd64 公网启停矩阵通过，含逐入口隔离、旧 none/错 UUID/错配拒绝和原配置恢复；bridge 双入口加密后的真实整机重启也通过，原容器自然启动、URI/材料权限/调度及累计保持。其它客户端、算法、arm64、其它拓扑加密重启与完整能力仍待验。 |

4C.7 单 Peer WireGuard 先以 `wireguard prepare` 生成本机私密身份，仅输出公钥等公开状态，
交换公钥后用 `wireguard peer` 固定唯一 RFC1918 IPv4 `/32` 对端；endpoint 可填字面 `IPv4:端口` 或 `[IPv6]:端口`。
IPv6 使用压缩小写形式的全球单播或唯一本地地址。监听及 endpoint 端口均为 `1024–65535`。
降级到只接受 IPv4 endpoint 的版本前，须先把该部署的 IPv6 endpoint 改回可达的 IPv4 endpoint。准备和设置对端仅适用尚无 WireGuard 和控制角色的部署；
私密目录/文件为 `0700/0600 root:root`，拒绝覆盖或更换已有密钥/Peer，手工配置仍走原完整规格入口。
控制连接菜单 `18` 提供状态、本机准备、设置对端、启动和临时停止。
首次 `wireguard start` 显式确认后复用配置事务增加 WireGuard 集成，可能更新并检查全部署；
已登记 `start/stop` 仅操作精确审计的 WireGuard 容器。`stop` 保留规格和容器，
`up/restart` 可重新启用；有 `control/control_sync` 依赖时拒绝单独停止。
沿用现有 owner/preflight/run/cleanup/health，拒绝归属漂移。CLI 示例及定向、隔离 amd64 真实验收证据见实施计划；
4C.8 的同隧道主控重绑定及 4C.9–4C.11 的单 Peer 连接迁移见下文；
无角色多 Peer 集合管理见 4C.12，主控新身份恢复见 6A.19/6A.23，原生双架构、重启、公网边界不变。

4C.8 新增 `control rebind --invite <私有文件> [--yes]` 及控制菜单 `19`。
须先停用被控自动同步，认证新邀请后显式替换旧主控受管账号；
保留 WireGuard 密钥/地址、入口映射、本机账号及累计，API 端口可变化。
先校验旧受管快照和全部账号映射；同 ID 认证身份及异 ID 凭据碰撞门禁保持。
仅控制身份 tuple 变化时重置版本基线，同身份重试仍校验 revision/digest。
复用原锁、私密邀请、健康和失败/INT/TERM 恢复；同版幂等。
普通 sync/reconnect 拒绝旧主控邀请，再次显式 rebind 可主动切回。
客户端/事务/控制菜单及隔离 amd64 双部署生产 CLI、真实业务检查通过，
该入口保持 WireGuard 参数不变，网络参数更新见 4C.9–4C.11；完整状态保持 `deferred`。

4C.9 增加 `wireguard migrate` 和 WireGuard 子菜单 `6`，限已登记且运行健康、
无控制角色的 4C.7 canonical 三件套。可合并更换本机地址/监听端口、Peer 地址/公钥、
endpoint 及轮换本机密钥；省略保持，endpoint `none` 清空，同配置不重建。
可信 net 镜像核旧密钥配对并生成新密钥，候选 root `0700/0600`，
原配置事务在精确停服/接口消失后整体交接私密目录，失败和 INT/TERM 恢复旧 inode。
目录/运行归属漂移保留现场，普通恢复不能跨迁移覆盖密钥。
定向及隔离 amd64 双部署生产 CLI、双方轮换、失败恢复后加密流量和幂等检查通过。
双方逐端迁移会暂时断联，单端健康不等于远端连通；未扩展多 Peer、关联控制角色和灾备范围。

4C.10 将同一迁移入口扩展至固定隧道地址的主控和已接入被控：
旧输入、新候选均须匹配角色登记的本机/Peer 地址，允许更新密钥、监听端口和 endpoint，
保留角色身份、同步版本、账号、入口及累计。主控先停控制日志调度、控制面 Fail2ban，
被控先停自动同步；拒绝残留来源挑战。成功后沿用原邀请，防护重新执行 fresh 来源核验。
失败和 INT/TERM 恢复撤销主控 Peer 授权，须重新邀请，不能沿用成功路径的授权。
定向与隔离 amd64 真实双端业务、旧邀请、来源更新和失败恢复通过。
6A.40 另补正式 `.7` 本地完整独立内核双机的固定地址密钥/端口迁移：
实际内核与持久 endpoint 一致、原控制规格/邀请保持，原日历恢复后自主修改
传播、严格 TLS 和完整正文计量通过；不外推关联改址或迁移失败恢复。
4C.11 允许主控/已接入被控将角色地址与 canonical 隧道三件套关联迁移。
仅白名单地址变化，主控同时撤权；身份、API 端口、版本、账号和累计冻结。
失败及 INT/TERM 恢复旧地址/密钥并保持主控撤权；普通回滚拒绝跨控制地址。
双方逐端迁移后重新邀请、同步及 fresh 来源核验，依赖调度/防护门禁与 4C.10 相同。
定向与隔离 amd64 真实双端改址、加密业务、旧邀请拒绝、版本保护及失败恢复已验。
6A.41 另补正式 `.7` 本地完整独立内核的关联改址、持久 `/32`、自动撤权、
新源/目标拒绝旧 token 与邀请、新邀请恢复及原日历 `4 → 5` 自主传播和业务计量。
首轮 fresh source-check 返回 `rc 15`，probe/回执命中不计见证成功；正常关机后
从新 child 接续，未扩大 30 秒窗口、未验控制面防护。
6A.42 补齐正式 `.7` 同一固定单 Peer 主控的完整内核真实 bind 失败恢复：
仅占候选新地址端口，绑定候选规格/实际 WG 地址及同容器 `die 78/Errno 98`，
故障保持至旧地址 healthy/no-op 后释放；正式 `rc 14` 恢复旧 tuple 并仅撤权，
旧 token `401`、旧邀请授权失配 `rc 11`、新邀请同版无变化同步、原调度及业务通过。
两次验收断言失败和三次正常关机原件保留，不重跑迁移；不外推信号/断电及其它故障，
本轮未重测自主传播。fresh 来源见证、新机灾备、公网、多 Peer、arm64/IPv6 仍缺。
6A.43 从 6A.41 原失败磁盘的新 child 单次跟踪正式来源检查，仍为 `rc 15`：
helper verified、二次快照相等后，30 秒相对时限检查拒绝，EXIT 进出均为 15。
默认 xtrace 无逐行计时，只定位本轮分支，不证明原失败同因或 fresh 来源见证成功。
断网独验绑定 1384 份原件，其中复核旧 1222 份；两次准备失败及正常关机原件保留，
未连接 A/B、改变源码/合同/支持状态或重复回归。
6A.44 随后在新 child 内预加载正式 ops helper 等待 stdin nonce，原主控
source-check 的错 nonce 对照与当前 nonce 唯一回执/verified 通过，CLI rc 0；
正式镜像和 helper/bundle 摘要绑定，原快照与 30 秒窗保持。双机正常关机、
父盘摘要保持、临时容器清场，断网独验绑定 1490 份原件，其中重核旧 1384 份。
只关闭固定本地预加载 helper 条件下的 server fresh 见证；完整 peer source-probe
CLI、防护及原失败同因未证，旧失败不改判，未连接/重启 A/B 或改支持状态。
6A.45 另从原父盘新建 child，先以全零 dummy nonce 完整执行正式 Peer
source-probe CLI rc 0，回执 inode/字节数/摘要/mode/uid/gid 及场景完全不变。
首轮准备只因清场时仍见部署锁而失败，未执行主控 source-check 或当前 nonce
probe、未生成 result；临时目录/探测容器为空，锁 owner 未查，无 timer 或
CLI 遗留归因，原失败与正常关机原件保留。仅将清场改为最长 110 秒只读观察，
要求连续两次稳定，不删锁或停 timer；唯一新轮再次新建 child、dummy 完整
CLI rc 0 且回执不变，清场后启动主控，观察新 challenge 后完整当前 nonce
Peer CLI rc 0、主控 rc 0，唯一 verified 与同 nonce 唯一回执匹配。
最终挑战/临时材料/容器/锁稳定清场，前后规格/文件/服务/WG 身份/限额保持，
累计不降、双端收发增长；驱动 149.230 秒、正常关机 5.131 秒、父盘摘要保持。
断网独验 exit 0、passed true，绑定 1691 份原件，含重核旧 1490 份；
仅补固定本地单 Peer 的完整 CLI 预热条件，不证明旧失败同因、稳定可靠性或
控制面防护，原 30 秒窗与 16 supported/14 deferred 不变，新机灾备仍缺。
公开摘要 `.tmp-native-control-vms-20261116/source-cli-warm-verification.json`。

6A.46 随后正式停同步、清授权/unit、collect/export/verify 后关机隔离旧源，
从官方 Debian base 建新 machine/SSH/Engine 身份的双空目标，每机 13 份源码及
五镜像绑定通过。正式 preview 不落地、apply 均成功，主控显式 rebuild 为新身份、
revision 0 并撤权；WG 身份/地址/密钥、业务、额度及累计保持。
旧 token 两次 401、旧邀请 rc 11、新邀请普通 sync rc 11，显式 rebind 成功后
原 `OnCalendar=*-*-* *:0/5:15` 同 boot/无 drop-in 自主 `0 → 1`。
严格 TLS 错 UUID 零原点请求；managed/core 正文 311296/286720 字节和计量增量通过。
两次驱动失败及独验初稿 glob 误判保留；重生成 deployment/spec 的精确摘要断言
通过 2 正/4 篡改反例，不放宽其它文件摘要或权限/属主。
成功恢复 1124.161 秒、正常关机 6.978 秒、QEMU exit 0/0，父盘及官方 base 摘要保持。
恢复联网按 digest pull，仅事后独验断网；最终 exit 0、passed/restore_verified true，
共绑定 3002 份原件，重核旧 CLI 1691 份和 rollback 1634 份（重叠不相加）。
公开摘要 `.tmp-native-control-vms-20261116/dr-verification.json`，
SHA-256 `2af6eb5d6d37d2b5d86bd8575db58c32ad52472d57f071d46bb963331a5d2b39`。
未连接/重启 A/B 或改运行源码/合同，未重复回归、推送或发布；
仅补固定本地单 Peer 新机恢复，公网多机、多 Peer、arm64/IPv6、其它核心、
信号/断电、控制面防护及长稳仍缺，16 supported/14 deferred 不变。
6A.47 另补正式控制防护单次 enable rc 14 后的恢复审计，Peer 当前 nonce CLI rc 0，
主控无 source-verified，恢复后唯一同 nonce 回执时间在原窗口内；具体分支与旧失败同因未证。
首轮审计在恢复不变量通过后遇部署锁断言失败，正常关机、失败保持，未采集 owner 或归因。
仅增加最长 110 秒只读清场观察，连续两次稳定；从原失败盘新 child 断网审计通过。
规格/文件/源码与实际镜像、WG/额度保持，累计不降、双向收发增长；
无控制 jail/owner/规则/挑战/临时探测残留，WS 保持，部署锁及 Peer 容器稳定清场。
严格 TLS 错 UUID 零原点请求，managed/core 正文 303104/278528 字节及 managed 计量增量通过。
最终审计 144.083 秒、正常关机 5.288 秒、QEMU exit 0/0，父盘摘要保持。
断网独验 exit 0、recovery_audit_passed true，绑定 1994 份（重核旧 1691 份），
整体 passed/control_protection_verified/failure_branch_proven 均 false。
独验首稿误套 active/enabled timer 断言的失败保留；修为原 inactive/空 UnitFileState
精确状态后只重跑独验。五容器均退出、无 OOM，专用卷无活动容器。
公开摘要 `.tmp-native-control-vms-20261116/protection-verification.json`，
SHA-256 `5a33de750c8e5b9bc811c1f072f493371379fe8939067528002ae9083e87a9cc`。
原启用及首轮审计失败不改判；不重复 enable，防护未通过、30 秒门禁及支持状态不变。

6A.48 随后补齐同一固定本地单 Peer 的正式关联改址 TERM 恢复：
候选规格/WG/内核地址实际切换后，绑定锁 owner、正式入口及迁移 Bash 身份，
pidfd 单次 TERM，正式 rc 143；旧址/WG 恢复且仅撤权，旧 token 401。
新邀请同版同步及原调度恢复，文件/22 份源码/镜像/额度保持，累计不降、
双向加密及严格 TLS/计量通过，managed/core 正文 270336/245760 字节。
断网驱动 483.320 秒、正常关机 5.138 秒，QEMU exit 0/0、父盘摘要保持。
独验两稿的默认端口/漏空 stop 失败保留，未重跑 guest；最终断网独验 1439 份，
重核旧 1222 份，四容器已退出、无 OOM、专用卷无活动容器。
公开摘要 `.tmp-native-control-vms-20261116/term-verification.json`，
SHA-256 `48661ce36089f7ba3d8e2326e2591fd82e85d7d10c3e4d181b47f623d6a01696`。
仅补固定 TERM 子项，其它信号/断电、公网、多 Peer、arm64/IPv6、防护及长稳仍缺；
未改源码/合同/支持状态、连接生产或重复回归、推送、发布。

6A.49 在正式 `.7` 本地完整内核双机单 Peer 的新带跟踪 enable 轮次定位拒绝：
21 次 result=pending，同一 Witness Bash 的 SECONDS 190→220，原 30 秒门槛
返回 HOST 10、外层恢复后 enable 14；只有挑战前 Snapshot，无 current/Recheck/Commit。
Peer 完整 CLI rc 0、宿主总耗时 31.983262 秒包含检查和清理，
不据此判断 HTTP 时点，不将 TCG/xtrace 新轮结论外推 6A.47 或旧失败。
恢复重建主控四服务 ID/StartedAt，使驱动 services 全等断言失败、exit 1 保留；
前后健康/静态/镜像/账目比较通过，未执行 final_peer/final_security，
故完整恢复审计和防护仍未通过。两 guest 正常关机 4.848023 秒、
QEMU exit 0/0、父盘摘要保持；两个容器 exit 1/0、无 OOM、私密卷无活动容器。
断网独验 1803 份、重核旧 1691 份，diagnosis_verified true；passed、
control_protection_verified、full_recovery_audit_verified、original_failure_cause_proven false。
公开摘要 `.tmp-native-control-vms-20261116/protection-diagnostic-verification.json`，
SHA-256 `c148a12c61c1d19a7a73fd8f6b2e2ff6a1701d6d4eb270d735f602885f600ccf`。
未改运行源码/合同/窗口/支持状态、访问生产或重复回归、推送、发布。

控制角色多 Peer 及原生宿主验收继续 deferred；被控空目标恢复见 6A.16，主控新身份恢复见 6A.19。

4C.12 为无控制角色的已启用 canonical 配置提供 `wireguard peers list/add/update/remove`
和菜单 `15 → 18 → 7–10`。按 RFC1918 IPv4 精确选择 `/32` Peer；更新只改选定项的
公钥/endpoint，逐字节保留本机身份与私钥，不能移除最后一项。沿用三件套及 `4096` 字节上限，
重复地址/公钥、本机引用及非规范配置拒绝。4C.14 的无角色多 Peer 本机迁移见下文；控制角色迁移仍限单 Peer，
无控制角色多 Peer 空目标恢复见 6A.22；全配置事务可能短暂影响其它连接。定向 helper `32`、CLI `106`、
事务 `144`、菜单 `90` 通过，三节点实际链路证据见实施计划；完整多服务器状态保持 `deferred`。

4C.13 增加显式 `control upgrade`、v2 `peers` 非空集合及逐节点 CLI/菜单。
旧单项格式严格兼容，升级保留身份、授权、revision/digest、账号和累计；HTTP/邀请/被控
仍使用 v1。每节点独立 ID、来源、token 和有效期，v2 邀请/撤销/来源检查强制 `--peer-id`。
先配置 canonical WireGuard `/32` 再登记控制 Peer，移除须先撤销且保留至少一项。
未登记隧道项可维护，已登记项须先移除控制登记；主控端口及账号版本共享，
配置事务可能短暂影响其它连接。v2 失败恢复仅保留可信快照中完整未变化的旧授权；
变化项禁用，无可信比较证据时全部禁用。v2 新身份灾备接续 6A.23，关联地址/密钥迁移和控制面
Fail2ban 明确拒绝。定向 CLI、菜单、WireGuard、备份及状态组已通过；
隔离 amd64 一主两被控事务及最终 API 双来源请求隔离已通过，证据见实施计划。
旧 bundle 须显式支持 v2 集合；完整灾备及原生环境缺口保留，整体状态不提前升级。

6A.8 将空目标恢复扩展到单 sing-box 双族 Hy2/TUIC 的已保存 `port_hopping` 规格。
候选重新校验，身份、累计及 tuple 保留；恢复后状态为 `stopped`，不恢复旧监督进程、
内核规则或运行态，重新启用须显式预检。宿主集成、控制角色、已有部署替换及完整灾备边界不变。

6A.9 接入桥接可达 `host_website` Reality 共存的空目标恢复；保留域名、地址及端口，
仅接受 host-gateway 或可路由 IP，并从规格重新生成 stream、验证能力 marker 和 Nginx。
回环、host 网络及未处理的 host-main 输入仍拒绝；宿主网站服务、内容与证书不在恢复范围。
恢复定向及集中完整合同 `65/65` 通过，入口 `529.143` 秒，证据见实施计划 6A.9；
原生宿主、arm64、公网和完整灾备继续 deferred。

6A.10 接入 schema `3`、`enabled=false` 的 webroot 续期登记，原字节和私密权限保留。
仅停用登记不恢复调度；非 DNS 登记夹带凭据继续拒绝，webroot ACME 与启用登记扩展见 6A.18。
6A.11 保留已有 HTTP-01 规格，重建容器 UID/GID `0750` 空挑战根、只读挂载和双栈
`80:8088`；不恢复旧挑战文件，受限 CA 账户和启用续期扩展见 6A.18。恢复定向 helper `69`、
preview `51`、apply `66` 场景通过，与 6A.12 集中合同 `65/65` 通过，证据见实施计划。
6A.12 先持久登记精确暂存再解包或生成候选；准备期硬杀后核对原骨架、路径和权限，
仅回收登记暂存，不执行未验证 Compose、不改调度。定向 helper `72`、preview `51`、
apply `88`、集中合同 `65/65` 通过；未知暂存或篡改继续拒绝。
6A.13 接入 Geo `enabled=true`：仍按原字节恢复三文件并离线解析，安装及健康检查通过后
恢复每日 Geo 调度；停用或无 Geo 输入不接管已有调度，预览不安装调度。
流量与 Geo 使用独立私密持久快照，先统一检查外部漂移，再按 Geo、流量逆序撤销。
需要写 systemd unit 时，unit 与私密暂存须同文件系统；原子替换不回退为跨文件系统复制。
当前验收见实施计划，完整灾备和整体菜单管理仍为 deferred。

当前 ACME 恢复支持账户与域名密钥分别使用 EC-P256 或 EC-P384，也支持旧账户续期后换用 P-384 域名密钥。
以下各阶段记录保留当时的验收范围。

6A.14 接受 acme.sh `3.1.6`、单域名、账户及域名 EC-P256、standalone HTTP-01 `8080`，
须有对应 schema `2` 停用续期登记，且 `.tls.http01` 不启用。恢复器不执行归档 shell，
重建固定 9 文件，仅丢弃已知 CSR/暂态材料；拒绝 hook、DNS/SAN/RSA/EAB、
未知配置和自定义执行路径。可信 ops 容器无网络验证密钥、有序唯一证书链及固定 TLS 输出绑定，
保留 CA 账户和域名密钥，停用登记不安装续期调度。定向与本地 CA 实际续期验收见实施计划。
6A.15 仅在上述安全材料匹配且续期登记只有该域时，允许 schema `2` standalone 保留 `enabled=true`；
候选安装及健康成功后按 traffic、Geo、renewal 顺序安装适用任务。
三项独立私密持久快照，统一检查外部漂移后按 renewal、Geo、traffic 逆序撤销，
unit 沿用同文件系统原子替换；预览不安装调度，停用或无登记不接管外部续期任务。
此阶段未接入 webroot，后续扩展见 6A.18；启用 DNS/ALPN 及其它 ACME 组合继续拒绝，空 `data/acme` 不能授权启用续期。
定向 helper `85`、材料 `24`、preview `54`、apply `202` 及本地 CA 启用恢复后的实际续期通过，
apply 入口 `263.726` 秒，实际续期 `24.428` 秒；日常 `docker-contracts` 34 项集成通过，入口 `262.522` 秒，证据见实施计划。
公网 CA、原生宿主/arm64、真实调度/整机重启和完整灾备仍待交付或验收。

4C.14 为无控制角色多 Peer 提供本机 `--address`、`--listen-port`、`--rotate-key`
迁移；至少显式提供一个本机字段，全部 Peer 地址、公钥及 endpoint 保持。
拒绝在多 Peer 迁移中使用任意对端字段，避免隐式选择；控制角色范围不扩大。
菜单沿用 `15 → 18 → 6`，使用原私密候选、配置事务及健康失败/INT/TERM 恢复。
本机地址或密钥改变后须逐端更新远端，服务重建可暂时中断全部连接，单端健康不证明远端连通。
定向 helper `34`、CLI `126`、事务 `152`、菜单 `91` 通过，入口 `68.771` 秒；
三独立 Engine/netns 的双链加密、业务/累计及健康失败恢复通过，入口 `269.265` 秒。
独立复审无实质问题，发布信任为离线夹具；证据及原生环境边界见实施计划。

6A.16 接入 canonical 单 Peer 无角色或已接入被控的同架构 v3 空目标恢复：
严格核三件套、清单、摘要及 `root:root 0700/0600`，可信 net 镜像验证密钥配对，
保留密钥、双方地址、被控身份/连接/受管快照/版本、账号与累计。
被控须先停自动同步，归档不得含 `secrets/control-sync`；恢复后重新邀请并手动同步，
保留版本防倒退门禁。先停止旧节点，不能同时运行同一 WG 身份。
不恢复接口、ifindex、alias、运行归属或来源挑战；目标重新预检。
失败撤销先停容器，再证明接口消失才清私密材料；残留接口或探测失败保留现场。
本阶段不接主控，后续新身份恢复见 6A.19，无控制角色多 Peer 见 6A.22；其它宿主集成、控制角色多 Peer、已有部署替换和完整灾备继续拒绝。
helper `93`、材料 `24`、preview `67`、完整 apply `227` 项及隔离 amd64 真实双端恢复通过；
真实恢复入口 `293.748` 秒，发布信任明确为离线夹具，证据见实施计划。整体支持状态不升级。

6A.18 接入同架构 v3 空目标、单域名 EC-P256 受管 webroot ACME 与启用续期恢复。
要求 `.tls.http01=true`、已有 Nginx TLS `21–25/27/29`、匹配 schema `3` 登记；
固定 `/var/lib/padm/acme-webroot` 且不得含 `Le_HTTPPort`。停用登记携带 ACME 同样严格绑定；
启用时登记目录只能有该域且材料完整。复用 9 文件安全重建、空挑战根及三任务恢复事务，
不执行归档 shell。helper `96`、材料 `28`、preview `69`、专用 apply `16` 通过，
定向入口 `84.124` 秒；真实验收结果见实施计划。DNS/ALPN、任意路径/hooks/SAN/RSA、
公网 CA、原生宿主/arm64、真实调度/重启和完整灾备继续待交付或验收。

6A.19 接入隔离旧主控后的单 Peer 新身份空目标恢复。显式 `--rebuild-controller`
及隔离确认只重建主控/Peer 身份、撤销授权并将 revision 归零；保留 API 端口、
WireGuard 密钥/地址、账号及累计。原规格/发布状态须一致，拒绝控制日志登记、
来源/历史日志及持久同步授权；被控须新邀请后显式 rebind，普通版本及凭据碰撞门禁保留。
helper `102`、材料 `28`、maintenance `38`、专用 apply `18` 及隔离 amd64
真实双端恢复/rebind/业务/累计通过；真实入口 `365.034` 秒，发布信任为离线夹具。
v2 集合新身份恢复接续 6A.23；原身份恢复、已有部署替换、原生宿主/arm64 与完整灾备仍未支持。

6A.20 接入单域 EC-P256、schema `4`／`alpn` ACME 与启用续期恢复，
固定 `Le_Webroot='alpn'`、`Le_TLSPort='8443'`，拒绝残留 HTTP 端口及验证方式混用。
允许合法 HTTP-01 入口共存；唯一启用登记及完整材料门禁保持，复用原恢复/调度事务。
helper `105`、材料 `32`、专用 apply `16` 及本地 CA 真实初签、空目标恢复、
挑战失败恢复和成功续期通过；真实入口 `112.758` 秒，发布信任为离线夹具。
ALPN 续期会临时停启占用 `443` 的受管服务，不承诺零中断；
DNS 启用续期、任意 hooks/端口、RSA/SAN、原生宿主/arm64/公网及完整灾备继续待验或拒绝。

6A.21 接入单域 EC-P256、schema `1`／`dns_acmedns` ACME 及匹配唯一启用续期登记。
域配置四个 `ACMEDNS_*` 字段与归档私密凭据精确绑定，规范 HTTPS 地址和有界 DNS 等待；
拒绝自监听端口、其它 provider、hooks/未知字段，沿用原 9 文件重建及离线 OpenSSL 校验。
外部 acme-dns 注册/CNAME 须仍有效，恢复不重建外部服务或交互注册；不增加生产依赖。
helper `109`、材料 `35`、preview `75`、专用 apply `16` 和派发合同通过，入口 `71.658` 秒。
本地权威 DNS、标准递归解析器和 CA 的真实初签、空目标恢复及生产续期通过，
入口 `84.251` 秒；TXT/serial 改变，`85` 次 HTTPS 全成功且 Nginx 未重启，
凭据私密权限、密钥及累计保持，证据见实施计划；发布信任为离线夹具。
其它启用 DNS、SAN/RSA、公网 CA、原生宿主/arm64、真实 systemd/重启和完整灾备仍待验或拒绝。

6A.22 接入无控制角色 canonical 非空 WireGuard Peer 集合的同架构 v3 空目标恢复，
保留原三文件、全部 Peer 地址/公钥/endpoint、本机身份密钥、账号及累计。
沿用原候选与持久恢复事务；本阶段控制角色限单 Peer，v2 主控接续 6A.23；旧节点须先停止并确认接口消失。
helper `110`、材料 `35`、preview `77`、apply `26` 及派发合同一次通过，入口 `76.102` 秒。
隔离 amd64 三独立 Engine/netns 的网关恢复、双链加密、真实业务和累计通过，
入口 `218.121` 秒，发布信任为离线夹具，证据见实施计划。
其它宿主集成、已有部署替换和原生宿主/arm64/公网/重启仍待交付或验收。

6A.23 复用主控显式新身份恢复入口，同架构 v3 空目标接受 v2 非空控制 Peer 集合。
旧主控须停机隔离；原规格、发布状态及所有登记 WG 地址严格绑定，
保留完整 canonical 隧道集合、Peer 次序、地址/API、业务和累计。
主控及全部 Peer ID/token hash 换新且无交叉碰撞，全部授权停用/过期、revision 归零；
不导入旧认证日志及来源现场，各被控须逐端新邀请/rebind，再继续正常同步。
helper `113`、材料 `35`、apply `18`、派发合同及 preview `81` 通过，唯一预览测试桩
修复后仅补该叶。三独立 Engine/netns 的双旧邀请拒绝、双端 rebind、revision `1`
同步、双链加密、业务及累计通过，真实入口 `641.241` 秒；证据见实施计划。
不扩大 v2 关联迁移、控制面 Fail2ban、已有部署替换及环境范围，完整状态仍 deferred。

## 第一阶段验收

完成本阶段后，后续实现必须满足：

1. 新增 Docker 能力必须同步更新配置合同、Compose、控制命令和回归；实现及验证齐备后再升级 `features.json` 的支持状态。
2. 配置运行状态为 `supported` 的协议必须同时有核心、profile、生成配置和回归证据；管理工作流必须单独更新 `management_status`。
3. `host-integrated` 必须写明 `network_mode`、capability、device 和宿主规则所有权。
4. `deferred` 仅放行已声明支持的子集；未支持的组合和 `unsupported` 必须在安装前明确拒绝，不能偷偷调用原生安装器。
5. 原生公开协议 ID、`transport` 或 `udp_support` 改变时，Docker 阶段 3 回归必须发现矩阵漂移。
6. `features` 的每个兼容状态值必须与 `feature_matrix` 同名值一致；`supported` 功能的 `requires` 前置条件必须与实际校验一致。
