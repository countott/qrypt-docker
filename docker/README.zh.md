# qrypt-docker · Linux amd64 / FUSE3

使用 [qrypt 最新正式版](https://github.com/yinzhenyu-su/qrypt/releases/latest)的官方 Dockerfile 和上游入口。构建时只应用一项 Linux FUSE3 兼容修改，保留 libfuse3 已解析的 `uid`、`gid`、`umask` 和相应的启用标记。显式设置的 `umask=000` 也会保留。可查阅[权限补丁](fuse3-permissions.patch)。网盘授权、缓存、读写、上传与令牌刷新沿用上游实现。

## 挂载权限

在现有 qrypt 配置中合并以下字段。宿主机必须支持 FUSE，容器需要 `/dev/fuse` 和 `SYS_ADMIN`，挂载点的父目录需要共享传播。容器启动时的 `--umask=000` 控制本地新建文件，FUSE 的 `umask=000` 控制挂载显示，两者分别生效。

```toml
[mount]
allow_other = true

[mount.options]
linux = ["uid=99", "gid=100", "umask=000", "noexec"]
```

该示例显示为 `99:100 / 0777`，可到达挂载点的其他用户也能访问。只读场景请同时在 `[mount]` 中设置 `read_only = true`。私有配置单独放在 `0700` 目录，配置文件设为 `0600`。请勿把真实配置、令牌或缓存放进仓库或构建上下文。

## 手工验证

在支持 FUSE 的 Linux amd64 主机上进入本仓库根目录。以下命令验证本地工作树，版本显示为 `dev`。

```bash
docker build --build-arg COMMIT="$(git rev-parse --short HEAD)" -t qrypt:verified .
bash docker/check-fuse3.sh qrypt:verified
```

测试使用断网的本地样本，核对 root 和 UID 99 看到的文件及目录权限、偏移读取、停止退出码。不会读取 NAS 目录或网盘凭据。

## GHCR 自动构建

[工作流](../.github/workflows/qrypt-docker.yml)仅在 `countott/qrypt-docker` 的 `main` 分支运行。启用 GitHub Actions 后无需设置仓库变量。镜像地址为 `ghcr.io/countott/qrypt-docker`，每次发布同时更新 `vX.Y.Z-fuse3` 和 `latest` 两个标签。

- 推送工作流、权限补丁或挂载测试脚本的修改到 `main` 会触发构建和发布。
- 每天 UTC 05:23（北京时间 13:23）检查上游最新正式版。版本标签和 `latest` 指向同一镜像时跳过。任一标签缺失或两者不一致时重新构建并验证。
- 手动运行可打开 **Actions → qrypt Docker (FUSE3) → Run workflow**，选择 `main`。默认只构建和测试。勾选 `publish` 可强制重建并发布同一版本。

构建作业检出上游正式版对应的提交，应用[权限补丁](fuse3-permissions.patch)，用该版本的 Dockerfile 构建并运行断网挂载测试。补丁冲突或测试失败会停止发布。只有发布作业获得 `packages: write`，它复核分支和上游版本后直接推送已测试的镜像。CI 不修改分支、不连接 NAS，也不更新运行中的容器。

[GHCR 新包默认私有](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry#pushing-container-images)。拉取私有镜像时需要读取权限。强制重建可能更新同名版本标签，需要精确回退时请保留镜像摘要。

GitHub 可能暂停 fork 或连续 60 天无活动的公开仓库的[定时工作流](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows)。如首次推送时 Actions 尚未启用，请先启用工作流，再手动勾选 `publish` 运行一次。
