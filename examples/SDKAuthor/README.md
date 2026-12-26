# SDK author check · Swift / Objective-C 接入自检

Run `./scripts/test-sdk-author.sh` from the repository root on a Mac with Xcode and Python 3.9+. It builds both adapters, validates their shared catalog, and checks that they compile against iPhoneOS declarations. No device, signing team, AI service or network is needed. Compare a full ModuleDemo catalog with `.build/sdk-author/nap-sdk-check --baseline examples/SDKAuthor/module-demo.json catalog.json`. Exit codes are 0 for a match, 1 for a change requiring review, and 2 for invalid input.

## 先离线验证

在仓库根目录运行以下命令。需要已安装 iPhoneOS SDK 的 Xcode 和 Python 3.9+。多模块 API 需要使用包含本示例的开发提交。

```sh
./scripts/test-sdk-author.sh
cat .build/sdk-author/templates.json
```

脚本直接编译仓库的 [PilotModule 与 PilotModules](../../sdk/ios/PilotDebug/Modules.swift)，在 Mac 上分别注册两个独立组件，再联合注册并检查字段存在、敏感字段拒绝和目录基线。最后用 iPhoneOS SDK 对 Swift 和 Objective-C 模板做无签名编译检查。它不启动应用，不需要连接手机。

## 复制一个组件

- **Swift**　将 [SearchMetrics.swift](SearchMetrics.swift) 加入独立 QA 目标。在主线程持有 `let metrics = SearchMetrics()`。通过 `metrics.module()` 注册独立模块。联合接入时使用 `metrics.module(dependencies: ["index"])` 并一并注册 index 模块。
- **Objective-C**　将 [IndexMetrics.h](IndexMetrics.h) 和 [IndexMetrics.m](IndexMetrics.m) 加入独立 QA 目标。主线程持有 `NAPIndexMetrics *metrics = [NAPIndexMetrics new];`，通过 `[metrics module]` 取得声明。
- **宿主**　让 QA 目标和 PilotDebug 包依赖同时启用 DEBUG 与 NAP_DEVICE_QA。将声明交给 `PilotModules` 或 `NAPPilotModules`，显式设置允许观察的模块。会话与授权示例见 [ModuleDemo](../ModuleDemo/README.md)。模块弱引用对象，宿主需要保持对象存活。Swift 字段使用存储属性，Objective-C 使用正常声明的只读或读写属性。

用自己的模块 ID 和版本替换示例值，在相应事件发生时更新非敏感计数和布尔值。不要复制生产对象、凭据或自定义文本。字段名过滤无法判断字段值是否敏感。

## 验证已安装 QA 包的目录

先按 [ModuleDemo 真机接入步骤](../ModuleDemo/README.md) 启动同版本的 nap 主机和桥接，设置准确的 SESSION。目录读取需要 modules.list 与 runtime.inspect 授权。以下命令仅请求声明，未读取属性值。

```sh
set -o pipefail
nap modules.list "{\"target\":\"$SESSION\"}" | \
  .build/sdk-author/nap-sdk-check --baseline examples/SDKAuthor/module-demo.json -
```

[五组件基线](module-demo.json) 对应 ModuleDemo 完整会话。[两组件基线](baseline.json) 对应本目录模板的联合接入。比较时请保持授权范围一致。受限会话的隐藏模块和依赖会显示为移除。

首次接入自己的 SDK 时先生成候选基线。单独审核模块 ID、字段、依赖关系和版本，再把确认后的 JSON 文件纳入版本控制。不要直接覆盖已有基线。

```sh
nap modules.list "{\"target\":\"$SESSION\"}" | \
  .build/sdk-author/nap-sdk-check - > .build/sdk-author/candidate.json
.build/sdk-author/nap-sdk-check --baseline examples/SDKAuthor/baseline.json \
  .build/sdk-author/candidate.json
```

输入是带 `modules` 数组的 JSON 对象，上限 1 MiB。工具忽略顺序，去掉会话和请求标识，输出仅含已校验的目录或变更清单。版本按每个模块的完整标签精确匹配，包括依赖模块。单个版本升级、字段或依赖的新增和移除都会触发复核。工具不推断语义版本兼容性。字段的实际类型、可读性和运行时行为需要另外用真机的 runtime.inspect、state.read 或 state.verify 验证。

| 退出码 | 含义 |
| --- | --- |
| 0 | 通过格式校验，指定基线时与其一致 |
| 1 | 目录有效但有变更，查看 changes 数组 |
| 2 | 使用方式有误、读失败、空目录、声明非法、敏感名称、缺少依赖或依赖循环等 |

## 在真机验证模板和已有组件

先用 `./scripts/test-sdk-author.sh` 构建自检工具，再按 [ModuleDemo 真机步骤](../ModuleDemo/README.md) 运行 `./scripts/test-modules.sh --device`。在同一 checkout 执行下列命令。它会重启独立的 `org.nativeaipilot.ModuleDemo`，不会安装或读取业务 App。

```sh
python3 tests/sdk_author_device.py --device "$NAP_DEVICE"
```

脚本先启动 author 只读会话。示例直接编译本目录的两个组件，核对 search 和 index 的声明、联合快照及拒绝读取范围。随后分别对照 SwiftUI 和 OC/UIKit 的五组件基线，最后用受限会话验证权限收窄时可以检出三个缺失模块。仅在内存中传递原始目录。
