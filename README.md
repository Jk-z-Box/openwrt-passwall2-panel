# OpenWrt PassWall2 快捷管理面板 (`openwrt-passwall2-panel`)

为 OpenWrt 的 `luci-app-passwall2` 提供**免登录 OpenWrt 后台**的独立快捷 Web 管理面板，支持局域网自定义快捷域名（默认 `op.passwall`）、OpenWrt LuCI 菜单管理与命令行 `pw2` 快捷管理。

---

## 核心特性

1. **独立快捷 Web 面板（免登录 OpenWrt）**
   - 独立管理密码登录（加盐哈希存储 + 防爆破限流 + Cookie/Token 会话控制）。
   - 纯离线单页响应式前端，不依赖外部 CDN，支持手机与电脑端及深浅色主题切换。
   - 精简聚焦，仅保留核心高频操作：
     - **基本设置**：PassWall2 运行状态、启停/重启、总开关、主节点选择（自动识别 `_shunt` 分流节点并联动分流默认节点）、本机代理、客户端代理、Socks 开关、基础 DNS/日志选项。
     - **节点列表**：节点查看/分组筛选/搜索、一键切换当前节点、TCPing 节点测速（支持单节点与批量并发测速）、手动触发订阅更新与实时日志查看。

2. **两种快捷域名访问模式（支持后期随时修改）**
   - **免端口模式（默认推荐）**：直接通过 `http://op.passwall` 访问。原理是在 LAN 接口绑定独立虚拟别名 IP（默认 `10.254.254.254`），通过 `nftables` / `iptables` 将该别名 IP 的 80 端口流量转发至独立 `uhttpd` 端口，与 OpenWrt 原生 LuCI 80 端口零冲突。
   - **独立端口模式**：通过 `http://op.passwall:8088` 访问，不绑定额外虚拟 IP。

3. **OpenWrt LuCI 管理菜单**
   - 自动适配新版 **JS LuCI（OpenWrt 21.02 / 22.03 / 23.05 / 24.10 / ImmortalWrt / iStoreOS）** 与经典 **Lua LuCI（OpenWrt 19.07 / LEDE）**。
   - 菜单位置：`服务 -> PassWall2 快捷面板`，支持查看运行状态、启动/停止/重启、修改快捷域名/访问模式/端口/别名 IP、重置面板管理密码。

4. **命令行快捷管理 (`pw2`)**
   - 安装后在路由器终端直接输入 `pw2` 即可呼出交互式菜单，也支持直接传参操作。

---

## 一键部署

在 OpenWrt SSH 终端中执行以下命令之一即可开始交互式安装（安装过程中可设置管理密码、快捷域名、访问模式与端口）：

**使用 `curl`（推荐）：**
```sh
sh -c "$(curl -fsSL https://raw.githubusercontent.com/Jk-z-Box/openwrt-passwall2-panel/main/install.sh)"
```

**使用 `wget`：**
```sh
sh -c "$(wget -qO- https://raw.githubusercontent.com/Jk-z-Box/openwrt-passwall2-panel/main/install.sh)"
```

**若路由器缺少完整版 `curl`/`wget`，可使用 `uclient-fetch`：**
```sh
uclient-fetch -qO /tmp/pw2_install.sh https://raw.githubusercontent.com/Jk-z-Box/openwrt-passwall2-panel/main/install.sh && sh /tmp/pw2_install.sh
```

---

## 命令行 `pw2` 使用说明

```text
pw2                 打开交互式管理菜单
pw2 status          查看运行状态与访问地址
pw2 start           启动快捷面板
pw2 stop            停止快捷面板
pw2 restart         重启快捷面板
pw2 passwd          修改面板管理密码
pw2 domain [域名]   修改快捷访问域名
pw2 mode            切换访问模式 / 修改端口与虚拟别名 IP
pw2 info            查看配置、DNS 与防火墙诊断信息
pw2 update          在线更新到最新版本
pw2 uninstall       彻底卸载快捷面板
```

---

## 兼容性说明

| 组件 | 兼容范围 |
| :--- | :--- |
| **OpenWrt / 衍生固件** | OpenWrt 19.07 / 21.02 / 22.03 / 23.05 / 24.10、ImmortalWrt、iStoreOS |
| **防火墙引擎** | `fw4` (`nftables`) 与 `fw3` (`iptables`) 自动识别 |
| **LuCI 框架** | 现代客户端 JS LuCI 与传统服务端 Lua LuCI 自动适配 |
| **CPU 架构** | 全架构通用（x86_64 / ARM64 / ARM / MIPS 等纯脚本+静态前端） |

---

## 更新与卸载

- **更新**：终端运行 `pw2 update`
- **卸载**：终端运行 `pw2 uninstall`（自动清理服务、防火墙规则、dnsmasq 解析、LuCI 菜单及配置文件）

## License

[MIT](LICENSE)
