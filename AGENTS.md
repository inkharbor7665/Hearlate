# Hearlate 开发约定

- macOS 客户端在根目录，Python 后端在 meeting_translate/，Windows 客户端在 windows/。两套客户端分别测试。
- 只提交源码和虚构样例。不要加入真实会议、词库、日志、机器路径、访问凭证、证书或构建产物。
- 开发时使用临时 MEETING_HOME。默认构建只生成临时应用。不要替换已安装应用，不使用个人钥匙串或真实云服务跑测试。
- 录音的两条时间轴要对齐。只有识别副本可以降噪。云端明确返回空文本时保留空白，失败重试时只补失败段。
- 修改路径或配置后，核对 Swift、Python 和安装脚本读取的值，并运行 bash tests/run.sh。Windows 另见 README.md。
