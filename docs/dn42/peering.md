# DN42 Peering · AS4242422323

可选上海腾讯云（IPv4 / IPv6）或家庭联通（IPv6），也可以双接。每个节点独立终结 WireGuard
和 eBGP。公网地址只用于 WireGuard，隧道内交换 DN42 IPv6 路由。

## 可直接发给对方的消息

选定节点后保留对应的配置块，替换尖括号里的字段。双接时分别填写两组隧道地址。
腾讯云的两个公网地址共用同一个公钥和端口，每条隧道选择一个 Endpoint。

```text
你好，我是 AS4242422323，想与你建立 DN42 IPv6 Peering。
可以选择以下任一节点，也可以双接。请告诉我你的 ASN、节点、WireGuard 公钥、
公网 Endpoint（如有）、隧道地址和 MTU。请只发送公钥。

Our ASN: AS4242422323
Our prefix: fdcb:dded:cbcc::/48
Protocol: WireGuard + eBGP (IPv6 unicast)
Suggested MTU: 1380

[Shanghai / tencent-sh / Tencent Cloud / IPv4 + IPv6]
Choose one endpoint:
  IPv4: 43.142.121.166:<our UDP port>
  IPv6: [2402:4e00:c033:b00:4e82:1192:e0f4:0]:<our UDP port>
WireGuard public key: /ktXdTPZclEwEyN5BzbTZ3JT8OuXTqdbZjbnFyedb00=
Our tunnel IPv6: <our Tencent link address>/127
Your tunnel IPv6: <your Tencent link address>/127

[China Unicom / rin / IPv6]
Endpoint: rin.home.lolicon.cyou:<our UDP port>
WireGuard public key: z3XndJnzBW9D+S6flQ+nlJH+WlrCcGtImdN4kUb/LGM=
Our tunnel IPv6: <our rin link address>/127
Your tunnel IPv6: <your rin link address>/127
```

## 对方回填

```text
Your ASN:
Preferred node: tencent-sh / rin / both
Preferred transport for tencent-sh: IPv4 / IPv6
Your location and network:
WireGuard public key:
Endpoint (hostname or IP and UDP port):
Your tunnel IPv6:
Our tunnel IPv6:
MTU:
Contact:
```

## 分配端口和地址

- 我方 UDP 监听端口取对方 ASN 去掉前缀 `42424` 后的十进制数。
  例如 AS4242421234 对应 UDP 21234。对方的监听端口由对方给出。
  先检查端口是否有效、空闲且已放行。UDP 23230 保留给内部骨干。
- 新建会话建议使用一对相邻的链路本地地址。例如腾讯云可用
  `fe80::2323:1234:0/127`（我方）和 `fe80::2323:1234:1/127`（对方），
  rin 可用 `fe80::2323:1234:2/127` 和 `fe80::2323:1234:3/127`。
  这是示例，确认地址未占用后再分配。BGP 邻居使用对端地址并绑定对应接口。
- 对方在 NAT 后且没有固定 Endpoint 时，腾讯云可省略 HostName 和 Port，
  由对方发起握手并设置 PersistentKeepalive 为 25 秒。rin 当前要求对方提供 Endpoint。
- 双接需要两个 WireGuard 接口、两条 BGP 会话。使用 BIRD 选路时关闭
  WireGuard 自动路由，避免两个接口争用同一前缀。
