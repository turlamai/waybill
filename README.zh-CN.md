# Waybill

[English](README.md) · **简体中文**

Waybill 是独立于 GUI 框架的 Racket 软件打包、签名和更新分发库及命令行工具，Rivet 和 Glaze 是首批集成对象。

## 状态

主分支 0.1 基线支持九种原生安装包、GPG 签名、Windows Authenticode 签名、macOS 签名与公证、Ed25519 发布清单验证、安全下载、更新选择和可恢复的单文件安装事务。Rivet 和 Glaze 正在集成。原生工具及签名证书需要调用方准备；库测试通过不代表所有平台安装及签名流程均已验收。

首轮实现范围和两个框架的接入方式见[架构说明](docs/architecture.md)。

## 安装

从包目录安装：

```sh
raco pkg install waybill
```

## 打包及命令行

支持 DEB、RPM、AppImage、Flatpak、Snap、MSI、NSIS、DMG 和组件 PKG。`raco waybill --help` 列出校验、下载及全部九种构建命令。库接口位于 `waybill/packaging/`。

## API

`download-artifact!` 通过 HTTPS 获取制品；`receive-artifact!` 接收调用者提供的输入端口；`verify-artifact!` 校验现有文件。调用者负责认证元数据，提供大小、SHA-256 和可选签名验证回调。回调返回 `#f` 或抛出异常时拒绝制品。通过全部验证后才替换目标文件。访问私有 HTTPS 服务时，可通过库的 `#:trusted-ca-file` 参数，或在 `raco waybill download HTTPS_URL FILE SIZE SHA256 MAX_BYTES` 后追加 `--ca-file PEM_FILE`。指定的 PEM 根证书仅替代本次下载的默认信任根，证书及主机名验证仍为强制要求。`waybill/manifest/ed25519` 提供签名发布清单验证；`waybill/install/transaction` 提供单文件安装与恢复。应用目录替换和进程重启仍由调用方负责。

### 非包管理器管理的单文件安装与卸载

`waybill/install/transaction` 提供 `install-file!`、`uninstall-file!` 和 `recover-file-install!`。调用方需先停止应用并保证父目录可信。卸载返回 `'removed` 或 `'absent`；恢复操作撤销未提交的卸载，或完成已提交的清理。原生包管理器负责其管理的软件卸载。事务支持进程中断恢复，不保证断电持久性。

## 从源码开发

克隆本仓库，在仓库根目录运行以下命令：

```sh
raco pkg install --auto --no-docs --name waybill --link "$PWD"
raco test -p waybill
raco setup --doc-index --check-pkg-deps --pkgs waybill
```

CI 使用 Racket 9.0 和 9.3，在 Linux、macOS 和 Windows 上验证制品传输。反馈入口见[贡献指南](CONTRIBUTING.md)和[安全政策](SECURITY.md)。

## 许可证

[MIT](LICENSE)。
