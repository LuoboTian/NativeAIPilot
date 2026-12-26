# SDK author check · Swift / Objective-C 接入自检

Run `./scripts/test-sdk-author.sh` from the repository root on a Mac with Xcode and Python 3.9+. It builds both adapters, validates their shared catalog, and checks that they compile against iPhoneOS declarations. No device, signing team, AI service or network is needed. Compare a full ModuleDemo catalog with `.build/sdk-author/nap-sdk-check --baseline examples/SDKAuthor/module-demo.json catalog.json`. Exit codes are 0 for a match, 1 for a change requiring review, and 2 for invalid input.

For a typed comparison, use `.build/sdk-author/nap-sdk-check --contract --baseline examples/SDKAuthor/baseline.contract.json .build/sdk-author/templates.contract.json`. Contract mode accepts two complete replies from a single session or a previously reviewed v1 contract. Pure additions are compatible (0), removals of fields or modules and type changes are breaking (1), version or dependency changes require review (1), and incomplete evidence fails closed (2).

## 先离线验证

在仓库根目录运行以下命令。需要已安装 iPhoneOS SDK 的 Xcode 和 Python 3.9+。多模块 API 需要使用包含本示例的开发提交。

```sh
./scripts/test-sdk-author.sh
cat .build/sdk-author/templates.json
```

脚本直接编译仓库的 [PilotModule 与 PilotModules](../../sdk/ios/PilotDebug/Modules.swift)，在 Mac 上分别注册两个独立组件，再联合注册并检查字段存在、敏感字段拒绝、目录基线与类型契约。最后用 iPhoneOS SDK 对 Swift 和 Objective-C 模板做无签名编译检查。它不启动应用，不需要连接手机。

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

## 对比字段类型与升级风险

原有目录命令保持不变。额外开启 `--contract` 后，可先用模板对照两个版本的接口。Mac 样例通过 Swift 存储属性与 Objective-C 属性声明检查模板字段，完整运行时类型发现由真机覆盖。

```sh
.build/sdk-author/nap-sdk-check --contract \
  --baseline examples/SDKAuthor/baseline.contract.json \
  .build/sdk-author/templates.contract.json
```

真实接入时，在同一次授权会话中取得完整的 `modules.list` 和 `runtime.inspect` JSON 回包，分别放入 `catalog` 和 `runtime`。示例用 Python 在内存中组合二者，只有去掉会话与请求标识后的候选契约写入本机。

```sh
set -o pipefail
python3 - "$SESSION" <<'PYTHON' | .build/sdk-author/nap-sdk-check --contract - > .build/sdk-author/candidate.contract.json
import json, subprocess, sys
target = json.dumps({"target": sys.argv[1]})
def read(method):
    result = subprocess.run(["nap", method, target], capture_output=True)
    if result.returncode != 0:
        raise SystemExit("Cannot inspect the selected session")
    return json.loads(result.stdout)
print(json.dumps({"catalog": read("modules.list"), "runtime": read("runtime.inspect")}))
PYTHON

.build/sdk-author/nap-sdk-check --contract \
  --baseline examples/SDKAuthor/module-demo.contract.json \
  .build/sdk-author/candidate.contract.json
```

根据接入对象更换 [模板契约](baseline.contract.json) 或 [五组件契约](module-demo.contract.json)。首次为自己的应用建基线时，先审核候选契约，再将其存为单独的受版本控制文件。契约格式包含 `schemaVersion`、`modules`、`objects`，现支持版本 1。类型限于 boolean、number、string、enum。数值精度、可选性、枚举分支和 ABI 不在比较范围内。

| 结果 | 退出码 | 处理建议 |
| --- | --- | --- |
| compatible | 0 | 完全一致或仅新增字段、模块。新增项需检查白名单，只有完全一致时 matched 才为 true |
| review | 1 | 版本或依赖变化。核对发行说明、模块可用性和初始化顺序，复跑下游组件用例 |
| breaking | 1 | 字段类型变化，或模块、字段不再可见。先确认权限范围，再恢复原接口或迁移消费者与断言 |
| error | 2 | 声明非法、权限拒绝、会话不一致、目录截断、字段缺失、未声明的额外字段、null 或类型未知。先补齐证据，再比较 |

报告的 compatibility 取最高风险，changes 中每项都有 severity 和 action。对移除项，baselineModule 或 baselineMember 给出旧契约中按名称排序、从 1 起算的位置，避免输出当前不可见的旧模块名、字段名或依赖名。授权缩小与实际移除可能产生相同差异。运行时未能读取已声明字段时不会生成成功契约。

## 在真机验证模板和已有组件

先用 `./scripts/test-sdk-author.sh` 构建自检工具，再按 [ModuleDemo 真机步骤](../ModuleDemo/README.md) 运行 `./scripts/test-modules.sh --device`。在同一 checkout 执行下列命令。它会重启独立的 `org.nativeaipilot.ModuleDemo`，不会安装或读取业务 App。

```sh
python3 tests/sdk_author_device.py --device "$NAP_DEVICE"
```

脚本先启动 author 只读会话。示例直接编译本目录的两个组件，核对 search 和 index 的声明、联合快照及拒绝读取范围。随后分别对照 SwiftUI 和 OC/UIKit 的五组件基线，最后用受限会话验证权限收窄时可以检出三个缺失模块。四种入口均在内存中传递原始目录与类型清单，核对契约结果。对完整会话，脚本也用一份故意改错 Swift 和 OC 类型的临时基线对照原始真机结果。脚本另在 Mac 上修改回包副本，确认错配会话、未知类型和类型变化均能被检出。
