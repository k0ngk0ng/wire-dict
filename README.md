# WireDict

WireDict 是适用于 iPhone、iPad 和 Apple 芯片 Mac 的离线词典，支持 GoldenDict 用户常用的 MDX/MDD 词库。三个平台共用 Swift 词典引擎、SQLite 索引和 WebKit 词条视图。最低系统版本为 iOS 17、iPadOS 17 或 macOS 26。

## 在 iPhone 和 iPad 上使用

从源码打开 `WireDict.xcodeproj`，选择 WireDict 目标，在「Signing & Capabilities」中选择自己的开发团队和可用的 Bundle Identifier。选择已配对的 iPhone 或 iPad，按 ⌘R 构建并运行。真机安装需要 Apple 开发签名。GitHub Actions 的 `ios-packages` 包含未签名的真机 IPA、Apple 芯片模拟器应用和校验文件。未签名的 IPA 无法直接安装到普通 iPhone。

### 从云盘导入词典

1. 在「文件 → 浏览 → 位置」启用 iCloud 云盘或已登录的 OneDrive、Google Drive、Dropbox 等文件提供商。参见 [Apple 的第三方云服务设置说明](https://support.apple.com/zh-cn/102238)。
2. 在 WireDict 中点「选择词典文件夹」，打开对应的云盘并选定词典所在目录。也可以在「词典库」中点右上角的加号。
3. 如果云盘不支持文件夹选择，点「选择 MDX 和 MDD」，同时选中词典、配套资源和样式表，例如 `Book.mdx`、`Book.mdd`、`Book.1.mdd`、`Book.css`。也可稍后单独选中同名 MDD 补卷。
4. 等待词头索引完成即可查词。全文索引会在后台逐本生成。iPhone 点候选词进入阅读页，iPad 宽屏可在左右分栏中浏览。

应用按系统授权读取所选内容，保存独立离线副本，不要求在 WireDict 中输入云盘账号。导入前请确认设备有足够空间。更新时重新选择原文件，应用会询问是否更新同名词典。默认将收藏和历史保留在本机，跨设备同步需要单独开启。移除词典仅影响本机副本。原始词典请另行保存。

## Mac 和 iPhone 同步

两个位置各有用途。OneDrive 等网盘存放 MDX、MDD 和配套文件，WireDict 对原件只读。iCloud 云盘中的 `WireDict` 文件夹用来同步收藏、查词历史、词典顺序、分组和启停。每台设备独立维护离线副本与搜索索引。

1. 在 Mac 的「设置 → 云盘同步」中连接 iCloud 云盘。也可以手动选择自己创建的 `WireDict` 文件夹。
2. 在 iPhone 或 iPad 的「设置 → 跨设备同步」中连接 iCloud 云盘，选择同一个 `WireDict` 文件夹。请确认两端使用相同的 Apple 账户。
3. 每台设备先导入各自需要的词典。按相同的 MDX 文件名识别同一本书。若之前未保留来源权限，点「关联 OneDrive 词典文件夹」，选择原来的词库根目录。支持目录访问的网盘可在前台定期检查大小、修改时间以及分卷变更。网盘授权失效时须重新选择。新增词典需要手动导入。
4. 查看「立即同步」和「立即检查原件」旁的状态。应用启动、回到前台及使用期间会检查更新。离线修改在下次同步合并，同一条记录以较新的变更为准。iOS 在后台可能暂停，云端文件实际到达另一台设备的时间取决于文件提供商。

同步需要主动开启。已有和新增的历史、收藏等会以 JSON 文件存入选定的目录，能够读取目录的人也可以查看。请选择自己的专用文件夹。停止同步不会删除云端的既有记录。书签授权和本地路径不写入云端。

## 在 Mac 上使用

从 [GitHub Releases](https://github.com/k0ngk0ng/wire-dict/releases/latest) 下载以 `-arm64.zip` 结尾的文件，解压后把 `WireDict.app` 放入「应用程序」并打开。如果左侧已有历史记录、右侧显示词典数量，直接按 ⌘L 查词即可。首次使用可以点击「从经典版迁移」，也可以拖入包含 MDX、MDD 及配套样式的文件夹。首次导入时，先生成词头索引，再后台建立全文索引。

- 输入时自动预览精确匹配。用上下方向键预览候选，回车确认后写入历史。
- 上方书名按查询命中顺序排列。点击书名跳转，点击正文中的书名折叠。按住 ⌘ 点击词内链接可在后台打开新标签页。
- 双击正文中的词继续查询。点击扬声器播放原书录音。没有录音时可使用系统朗读。
- 在「词典库」拖动排序、填写分组或停用词典。搜索框支持 `*` 和 `?` 通配符。全文搜索使用独立索引，按短语匹配。
- 「Aa」切换统一阅读排版。深色模式自动调整写死的黑色正文和浅色背景，切回浅色恢复原色。
![WireDict 使用自制样本查词的深色界面](docs/preview.png)

## 全局快捷键

WireDict 运行时，按住 ⌘，在半秒内按两次 F11，主窗口会出现并选中查词框。窗口在前台时重复操作即可收起。键盘顶排默认为音量键时，请同时按住 Fn。唤起主窗口无需辅助功能权限。

打开「设置 → 快捷键」，点击「呼出或收起主窗口」右侧的快捷键，按下新组合并选择「单按」或「连按两次」。按 Esc 取消录入，点击右侧 × 清除绑定。如果其他应用占用了相同组合，请先释放再点击「重试」。

「选中取词浮窗」可单独录制，默认关闭。跨应用直接读取选区需要辅助功能授权，具体支持取决于来源应用。也可以选中文字后使用「服务 → 用 WireDict 查词」。

| 操作 | 默认快捷键 |
| --- | --- |
| 回到查词框 | ⌘L |
| 跨书搜索正文 | ⇧⌘F |
| 页内查找 | ⌘F |
| 跳到第 1 至 9 本命中的词典 | ⌘1 至 ⌘9 |
| 收藏或取消收藏 | ⌘D |
| 新建或关闭标签页 | ⌘T、⌘W |
| 后退或前进 | ⌘[、⌘] |
| 发音 | ⇧⌘P |
| 展开或收起侧栏 | ⇧⌘S |

## Mac 数据与格式限制

新版数据在 `~/Library/Application Support/WireDict`。退出应用后，可以整体备份或恢复该目录。`Preferences.json` 保存设置、历史、收藏和词典顺序。`Library` 保存导入的词典副本与索引。词典更新时可在「词典库」从原路径更新，也可以开启自动检查。云端文件首次导入需要下载完成，之后可用本地副本离线查词。

经典版的 `~/.goldendict` 保持独立。迁移按词典标题匹配顺序，历史和收藏按词目合并。旧收藏的层级不会带入。在线查询入口默认关闭，启用后需主动点击才会通过系统浏览器打开。嵌入词条的脚本默认禁用，因此依赖原书脚本的折叠、切换或交互可能不可用。

支持 MDict 1.x、2.x，含无压缩、zlib、LZO 和部分索引加密词典。需要注册密钥的词典、MDict 3.x 以及 DSL、StarDict 等其他格式尚未支持。全文搜索的分词和排序可能与经典版不同。

发布包采用临时签名，未使用 Developer ID 签名或提交 Apple 公证。macOS 可能提示无法验证开发者。下载后可用同名的 `.sha256` 校验文件检查完整性，也可以按下文从源码构建。

## 构建与验证

iOS 版使用 Xcode 26 或更新版本。iOS 应用本身不依赖 Homebrew。构建脚本默认使用 `/Applications/Xcode.app`，也可以传入 `DEVELOPER_DIR`。模拟器验收使用已安装的 iOS 运行时和自制样本，运行时会创建专用测试设备并在结束时删除。

在项目目录执行。当前构建环境为 Apple Silicon、Command Line Tools 的 Swift 6.3.3 和 macOS 26.5 SDK。构建脚本使用 `/opt/homebrew/opt` 下的 lzo 2.10、libogg 1.3.6、speex 1.2.1、libvorbis 1.3.7 静态库。测试还需要 Python 3，代码检查使用 ShellCheck、swift-format 和 clang-format。

| 命令 | 作用 |
| --- | --- |
| `bash Tools/ios.sh all` | 在 `Release/` 构建未签名的 iOS 真机包与 arm64 模拟器应用 |
| `bash Tests/ios.sh` | 在 iPhone 和 iPad 模拟器验证文件导入、联查、图片、音频解码、历史、收藏和离线重启 |
| `bash Tests/cloud.sh` | 在 macOS 使用真实文件协调接口和合成样本测试导入、补卷、拒绝损坏更新和断开源目录 |
| `bash Tools/lint.sh` | 验证目录、命名、格式、禁用写法和应用属性 |
| `bash Tests/run.sh` | 自动启动测试应用，验证分卷词典、音频、深浅色、界面操作和离线重启。使用独立样本，不修改个人词库 |
| `bash Tests/scale.sh` | 生成 9 本合成词典并测试180 万条词目的索引和查询耗时 |
| `bash Tests/scale.sh --existing` | 只读核验当前 WireDict 的词条、资源、音频、图片与全文索引。请在索引完成后执行 |
| `bash Tools/build.sh release` | 退出运行中的 WireDict 后构建 arm64 应用 |
| `bash Tools/package.sh` | 生成 ZIP、SHA-256 和依赖报告，解压校验签名及可执行文件 |
| `python3 -B Tools/cleanup.py` | 清理本项目生成的编译缓存和临时应用，保留发布包与验收结果 |

运行记录、校验值和合成样本截图在 `Results/`。请勿把个人词典、历史、缓存或私人截图提交到仓库。具体检查范围见 [验收约定](Tests/acceptance.md)。

首次构建请安装 Apple Command Line Tools 和依赖 `brew install lzo libogg speex libvorbis shellcheck`。

## 自动发布

向 `main` 推送或提交合并请求会并行运行 macOS 和 iOS 构建及端到端测试。iOS 构建包和测试证据保存在对应的 Actions 运行记录中。推送符合 `v主版本.次版本.修订号` 格式的标签后，GitHub Actions 会将标签版本写入应用。所有检查通过后，工作流发布同名 GitHub Release，附上 macOS 应用、跨平台源码和 SHA-256 校验文件。工作流使用 GitHub 提供的临时令牌，仅发布任务有仓库写权限。

## 来源与许可

本项目按照 [GPLv3 或后续版本](LICENSE.txt) 提供。MDict 读取逻辑参考 [GoldenDict](https://github.com/goldendict/goldendict/tree/b4f3fcdc) 与 [GoldenDict-ng](https://github.com/xiaoyifang/goldendict-ng/tree/v26.11.2)。RIPEMD-128 实现参考 GoldenDict 中 Michael Niedermayer、James Almer 和 Zhe Wang 的工作。静态链接库的许可文本随应用置于 `Contents/Resources`。应用不附带私人词典。
