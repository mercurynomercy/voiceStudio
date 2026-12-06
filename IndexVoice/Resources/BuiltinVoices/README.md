# 自带角色

规则：所有声音都只在本地，不进仓库。

自带角色请放在 `../BuiltinVoicesLocal/<角色名>/`。这个目录被 .gitignore 排除，只会打进你自己构建的 App。
格式和普通角色文件夹相同：`ref.wav`、`ref.txt`、`avatar.png`、`meta.json`、`emotions/`，不要放 `.cache/`。

本目录只保留这份说明。`.gitignore` 会忽略所有音频文件，所以放在这里的声音也提交不了。
