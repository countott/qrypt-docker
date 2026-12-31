# qrypt-docker · Linux amd64 / FUSE3

使用 [qrypt 最新正式版](https://github.com/yinzhenyu-su/qrypt/releases/latest)的官方 Dockerfile 和上游入口。构建时应用两项补丁。网盘授权、缓存、读写、上传与令牌刷新沿用上游实现。

- [FUSE3 权限](fuse3-permissions.patch)保留 Linux libfuse3 已解析的 `uid`、`gid`、`umask` 和相应的启用标记，包括显式配置的 `umask=000`。
- [挂载状态重试](mount-retry.patch)只影响 `qrypt mount` 对本机 Core 的挂载列表查询。单次查询仍限时 5 秒，前两次连续超时保留挂载，第三次连续超时按原流程卸载并报错退出。成功查到当前挂载后计数归零。

主动停止会取消正在等待的查询。其他客户端正常卸载后，挂载命令仍正常退出。非超时错误沿用上游处理方式。此补丁不改变 115 请求的超时设置，也不负责重启已经退出的容器。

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

测试使用断网的临时容器，核对 root 和 UID 99 看到的文件及目录权限、偏移读取及正常停止。随后只暂停测试容器内的 Core，验证连续两次超时后恢复读取、成功后重新计数，以及连续三次超时后报错退出。测试不读取 NAS 目录或网盘凭据。

## GHCR 自动构建

[工作流](../.github/workflows/qrypt-docker.yml)仅在 `countott/qrypt-docker` 的 `main` 分支运行。启用 GitHub Actions 后无需设置仓库变量。镜像地址为 `ghcr.io/countott/qrypt-docker`，每次发布同时更新 `vX.Y.Z-fuse3` 和 `latest` 两个标签。

- 推送工作流、任一补丁、`internal/cli/mount/attach.go` 或挂载测试脚本的修改到 `main` 会触发构建和发布。
- 每天 UTC 05:23（北京时间 13:23）检查上游最新正式版。版本标签和 `latest` 指向同一镜像时跳过。任一标签缺失或两者不一致时重新构建并验证。
- 手动运行可打开 **Actions → qrypt Docker (FUSE3) → Run workflow**，选择 `main`。默认只构建和测试。勾选 `publish` 可强制重建并发布同一版本。

构建作业先检查两项补丁均可从本仓库源码反向应用，再将两项补丁应用到上游正式版对应的提交，使用该版本的 Dockerfile 构建并运行断网挂载测试。补丁冲突或测试失败会停止发布。只有发布作业获得 `packages: write`，它复核分支和上游版本后直接推送已测试的镜像。CI 不修改分支、不连接 NAS，也不更新运行中的容器。

[GHCR 新包默认私有](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry#pushing-container-images)。拉取私有镜像时需要读取权限。强制重建可能更新同名版本标签，需要精确回退时请保留镜像摘要。

GitHub 可能暂停 fork 或连续 60 天无活动的公开仓库的[定时工作流](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows)。如首次推送时 Actions 尚未启用，请先启用工作流，再手动勾选 `publish` 运行一次。
