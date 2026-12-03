# Waybill

拟发布的 0.1 基线：支持 DEB、RPM、AppImage、Flatpak、Snap、MSI、NSIS、DMG 和组件 PKG 构建，以及 GPG 签名、macOS DMG 签名与公证、更新选择和安全下载。Rivet、Glaze 正在集成。原生打包工具需单独安装；库测试通过不等同于全部安装及签名流程已验收。独立命令行使用 `raco waybill --help`，其余构建接口位于 `waybill/packaging/`。

[English](README.md) · **简体中文**

Waybill 是用于下载和校验软件更新产物的 Racket 库，计划首先接入 Rivet 和 Glaze。

## 状态

初版 API 已进入开发验收，包已发布到 [Racket 包目录](https://pkgs.racket-lang.org/)，Rivet 和 Glaze 尚未接入。

首轮实现范围和两个框架的接入方式见[架构说明](docs/architecture.md)。

## 安装

从包目录安装：

```sh
raco pkg install waybill
```

## API

`download-artifact!` 通过 HTTPS 获取制品；`receive-artifact!` 接收调用者提供的输入端口；`verify-artifact!` 校验现有文件。调用者负责认证元数据，提供大小、SHA-256 和可选签名验证回调。回调返回 `#f` 或抛出异常时拒绝制品。通过全部验证后才替换目标文件。安装、重启及恢复不属于 Waybill。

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
