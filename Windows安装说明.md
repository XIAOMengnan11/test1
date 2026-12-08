# Windows 制作和安装 iPhone 安装包

无需自己有 Mac：GitHub Actions 提供云端 macOS，用 Xcode 编译。需要 GitHub 账号、iPhone、数据线、Apple 账号。上传的是应用源代码，不含你将来识别的图片。

1. 在 GitHub 创建仓库（建议 Private），将本目录的全部内容上传到仓库根目录，必须包含 `.github/workflows/ios.yml`，不要把整个外层文件夹再套一层。
2. 打开仓库的 Actions 页面，选择 Build iPhone IPA。若没有自动开始，点 Run workflow；等待完成。GitHub Actions 的免费额度和费用依账号与仓库设置而定，请检查 GitHub 的使用量和计费规则。
3. 构建成功后打开对应运行记录，在 Artifacts 中下载 ScheduleAssistant-unsigned，解压得到 IPA。若编译失败，请提供 Actions 的错误日志。这个构建流程尚未实测，不能保证第一次成功。
4. 在 Windows 下载 [Sideloadly](https://sideloadly.io/) 并按其官方说明准备 Apple 驱动，连接手机并信任电脑。在工具中选择该 IPA 和手机，用你自己的 Apple 账号签名并安装。不要把 Apple 账号密码或验证码发给别人。
5. 根据 iPhone 提示信任开发者，并在需要时启用开发者模式，然后打开应用。首次添加日程时授权日历写入。

IPA 是未签名的，不能直接复制到 iPhone 后使用；安装工具会用你的账号签名。免费 Apple 账号签名通常仅有效 7 天，需要续签；Sideloadly 也提供自动刷新功能，具体条件见其官方说明。安装或续签受 Apple 账号、iOS 和工具版本限制。App 安装后仍需检查图片识别与日历写入是否正常。

