# 自带角色（随源码提交）

每个子文件夹是一个角色，格式和普通角色文件夹相同：`ref.wav`、`ref.txt`、`avatar.png`、`meta.json`、`emotions/`。
不要放 `.cache/`。App 首次启动时把它们复制到用户的角色库。

只想打进自己构建的 App、不想进仓库的角色，放到 `../BuiltinVoicesLocal/`（已被 .gitignore 排除）。
放进这里的声音会公开，请确认你有权分发。
