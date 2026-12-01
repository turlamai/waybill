# Waybill

[English](README.md) · **简体中文**

Waybill 是用于下载和校验软件更新产物的 Racket 包骨架，计划首先接入 Rivet 和 Glaze。

## 状态

包和参考手册可以从源码构建。更新产物 API 与实现待完成，包尚未发布。

首轮实现范围和两个框架的接入方式见[架构说明](docs/architecture.md)。

## 从源码开发

克隆本仓库，在仓库根目录运行以下命令：

```sh
raco pkg install --auto --no-docs --name waybill --link "$PWD"
raco test -p waybill
raco setup --doc-index --check-pkg-deps --pkgs waybill
```

冒烟测试加载空的 `waybill` 集合。CI 使用 Racket 9.0 和 9.3，在 Linux、macOS 和 Windows 上验证骨架。反馈入口见[贡献指南](CONTRIBUTING.md)和[安全政策](SECURITY.md)。

## 许可证

[MIT](LICENSE)。
