# 参与贡献 Contributing

感谢你对 Clipin 的兴趣。Clipin 是 Swift 6 + AppKit 原生 macOS 应用，单进程、零第三方依赖，数据只存本机。贡献时请守住这几条：轻量优先、不加依赖、不联网、不上传用户数据。

## 开发环境

- macOS 14+，Swift 6 工具链。只装 Command Line Tools 即可，不需要完整 Xcode（测试用 Swift Testing）。
- 克隆后：

```bash
bash scripts/test.sh   # 运行单元测试
bash scripts/run.sh    # release 构建、打包 dist/Clipin.app 并启动
```

`scripts/build.sh` 只打包不启动；`scripts/setup-signing.sh` 可选，一次性创建本机自签名证书，让屏幕录制授权在重编后不失效。

## 约定

- 纯逻辑放 `Sources/ClipinCore/`（可单测），AppKit 界面放 `Sources/Clipin/`。
- 新增逻辑先写测试（红-绿-重构），提交前 `bash scripts/test.sh` 全过。
- 单文件原则上不超过 500 行。
- 不提交真实剪切板内容、截图、凭据或个人路径。
- 新增第三方依赖需先开 Issue 说明收益、体积与资源影响，达成一致后再提 PR。
- 提交信息用 `type(scope): 描述`，如 `fix(pin): keep original pixels when editing`。

## 提 Issue / PR

- Bug 请用 Bug 模板，写清 macOS 版本、复现步骤和期望行为；截图相关问题请说明显示器缩放倍率。
- 功能建议请用功能模板，先讲使用场景，再讲方案。
- PR 请关联对应 Issue，说明改动范围与验证方式（测试结果、真机验证了什么）。

## 许可证

提交贡献即表示你同意你的贡献以 [MIT 许可证](LICENSE) 发布。
