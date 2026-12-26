# iPhone 应用内实时 Agent

使用 [真机接入步骤](agent.md) 和 [页面授权说明](agent-ui.md)。当前仅支持 Mac 有线连接和主动接入的 QA App。执行由本地 nap 主机协调。默认使用 USB 长连接，不依赖局域网或手机端常驻后台服务。

## 启动

先启动 nap host，再从当前源码运行桥接。Swift 入口使用下列命令。将 swift 换成 objc 可运行同一个合成场景的 Objective-C 入口。

```sh
DEVICECTL_CHILD_NAP_SURFACE=swift python3 tools/nap/device.py \
  --device "$NAP_DEVICE" --bundle org.nativeaipilot.AgentDemo
```

桥接检查原机配对与有线状态，启动受限 QA 进程。手机端临时绑定 127.0.0.1 的随机端口，应用容器只交接端口号。Mac 从 usbmuxd 中按设备标识和 USB 类型选择同一台设备，发送一次性令牌与会话 ID。手机只接受一次连接，握手完成后关闭监听。断开后须重新配对应用会话。若系统不兼容，显式加 `--transport files` 使用旧文件桥。不会在执行中切换通道或重发写入。

Swift 的 PilotDebugSession 和 OC 的 NAPPilotDebugSession 共用实现。沿用各自的页面宿主，按需在 authorize 中允许 ui.tree、ui.watch、ui.delta、ui.screenshot、ui.wait、ui.batch、agent.run 和具体动作。默认只读模型会话拒绝页面操作。允许截图还需对目标窗口单独授权。仅使用合成非敏感测试数据。

## 页面更新

示例中的 SESSION 均替换为完整会话 ID。CLI 与 MCP 使用相同参数。

```sh
nap ui.watch '{"target":"SESSION","enabled":true}'
nap ui.next '{"target":"SESSION","after":0,"timeoutMs":2000}'
nap ui.watch '{"target":"SESSION","enabled":false}'
```

订阅时保存返回的 sequence，作为下次 ui.next 的 after。设备在订阅期间约每 60 毫秒比较一次已授权的页面树、窗口尺寸和 revision。发现变化后主动发出序号，主机只保留最新序号。消息不携带页面文本和图像。ui.next 从主机取事件，可等待 1 至 10000 毫秒。超时返回 notObserved。该机制会合并中间状态，不保证识别只有图像像素变化的情况。断开或权限变化后重新确认会话并订阅。

## 增量读取

```sh
nap ui.delta '{"target":"SESSION","image":true}'
nap ui.delta '{"target":"SESSION","baseId":"LAST_SNAPSHOT_ID","image":true}'
```

保存最近一次 ui.delta 的 snapshotId。第一次请求或基线不匹配时 reset 为 true，清空本地树。其余情况先按 removed 删除节点，再按 upsert 覆盖或插入，最后按 order 排序。当前返回的 snapshotId 也可以用于一次普通页面操作。作为增量基线的旧 ID 不会恢复操作权限。

image 默认为 false。启用时只比较已脱敏的两帧。imageKind 为 full 时替换整图，patch 时按 rect 的左上角像素坐标覆盖同尺寸区域，unchanged 时沿用旧图。CLI 返回 Base64 png，MCP 返回标准图片块。屏幕坐标为点，补丁坐标已是像素。图片基线只在应用内存中保留最近一帧，最多约 10 秒，过期后再次返回整图。页面树的基线随会话结束或权限拒绝清理。多客户端共享同一会话的单份基线，遇到 reset 按整份重建。

## 连续操作和目标

ui.batch 按给定顺序运行。每步须有唯一的前提标签 when、可执行节点 nodeId、动作 action 和新的结果标签 expect。输入需附 text，滚动需附 direction。每次派发前校验快照，派发后用 ui.wait 验证新标签，后续动作使用验证返回的新快照。

```sh
nap ui.batch '{"target":"SESSION","steps":[
  {"when":"Review order","action":"ui.click","nodeId":"confirm","expect":"Confirmed"},
  {"when":"Confirmed","action":"ui.back","nodeId":"back","expect":"Review order"}
]}'
```

agent.run 另需指定 goal。它根据可见标签和授权步骤组成的有向图选择最短路径，每次观察后重新判断。示例从 Review order 开始，先执行数组中编号 1 的输入，再执行编号 0 的点击。

```sh
nap agent.run '{"target":"SESSION","goal":"Confirmed","steps":[
  {"when":"Filter applied","action":"ui.click","nodeId":"confirm","expect":"Confirmed"},
  {"when":"Review order","action":"ui.input","nodeId":"query","text":"blue","expect":"Filter applied"}
]}'
```

- 每次最多 8 个步骤，每个步骤最多成功执行一次，整次执行上限 9 秒。目标唯一可见时无需执行。completed 中只包含已核验的步骤下标。
- 条件冲突、同等可选路径、无路径、不可操作、权限撤销或未确认时停止。仅当应用明确拒绝陈旧快照时，自动重新观察一次。遇到 outcomeUnknown 或 dispatched 为 true 的失败，不自动重试，先重新观察实际状态。
- 目标是已授权页面上的唯一标签。业务成功需另查 state 或 runtime。语音理解、任意跨 App 操作和开放式自然语言规划不在本轮范围内。

## 验证

```sh
python3 -u tests/agent_device.py --device "$NAP_DEVICE" --live
python3 -u tests/agent_device.py --device "$NAP_DEVICE" --latency
```

第一条运行增量和计划专项。第二条在同一已安装包上分别测量 Swift、OC 和两条传输路径。完整自动回归省略最后一个参数。物理拔线由独立的 --cable 用例验证。
