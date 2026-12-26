# NativeAIPilot GitFlow

日常集成使用 `develop`，正式发布使用 `main`。新开发从最新的 `develop` 切出，按工单组织改动。合并保留分支历史，可使用 PR 的合并提交或本地 `git merge --no-ff`。

| 分支 | 从哪里切出 | 用途 | 完成后合入 |
| --- | --- | --- | --- |
| `feature/<工单号>-<简述>` | `develop` | 新功能、普通修复、文档 | `develop` |
| `release/<主版本.次版本.修订号>` | `develop` | 候选版本、验收修复、版本号及说明 | `main` 和 `develop` |
| `hotfix/<主版本.次版本.修订号>` | `main` | 已发布版本的紧急修复 | `main` 和 `develop`，同步到受影响的活动发布分支 |

## 功能开发

```sh
git fetch origin --tags
git switch develop
git pull --ff-only origin develop
git switch -c feature/NAP-101-T07-login-recovery
```

按变更范围运行 [SDK 检查](.github/workflows/ci.yml) 或 [Agent 真机回归](docs/agent.md)。PR 说明对应工单、验证方式、实际结果、未覆盖项和兼容性影响。提交前检查暂存区，排除签名文件、设备标识、配对票据、业务数据和本地构建产物。

## 预发布和正式发布

1. 确定本轮范围后，从已验证的集成提交切出发布分支，例如 `release/0.1.0`。后续功能继续进入 `develop`，发布分支只接收本轮收口改动。
2. 预发布使用带注释的标签，例如 `0.1.0-alpha.4`。预发布标签指向发布分支上的已验收提交。新修复使用新标签，保留已发布标签的指向。
3. 正式发布时，将版本号、示例依赖和 [CHANGELOG](CHANGELOG.md) 更新到正式版本。核对 Swift Package Manager 标签与 [podspec](NativeAIPilot.podspec) 的版本一致，均不带 `v` 前缀。
4. 验收通过后将发布分支合入 `main`，在正式合并提交上创建带注释的正式标签。把发布修复合回 `develop`，核对远端分支、标签解引用和合并关系。
5. 紧急修复使用同样的正式标签规则。确认所有受影响的长线分支已包含修复后再清理临时分支。
