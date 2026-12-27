# 道路隔离带

在车道面板添加隔离带，选中后切换类型。绿化带沿用编号 3，城市隔离栏沿用 4，公路波形护栏使用 5。两种护栏固定占宽 0.25 m。路侧护栏可放在最外侧车道槽位。车道数据负责分隔交通，模型沿用道路分块渲染，不生成独立物理碰撞体。

绿化带保留可调宽度。宽度不足 0.38 m 只做路缘和土面，从 0.38 m 起布置单排绿篱，从 1.15 m 起布置双排绿篱，长度足够时加红叶灌木。预览图中的绿化带宽 2.2 m。以上尺寸为游戏美术参数。

## 生成与验证

在项目根目录执行以下 PowerShell。前两条 Blender 命令会根据脚本重新生成并覆盖同名 .blend 文件，手工修改源模型前请另存副本。source 由 .gdignore 排除，避免 Godot 直接导入 Blender 文件。

~~~powershell
$blender = 'E:/steam/steamapps/common/Blender/blender.exe'
$godot = 'E:/steam/steamapps/common/Godot Engine/godot.windows.opt.tools.64.exe'
& $blender -b --factory-startup --python-exit-code 1 -P models/medians/source/rails.py
& $blender -b --factory-startup --python-exit-code 1 -P models/medians/source/garden.py
& $godot --headless --path . --script res://models/medians/source/bake.gd
& $godot --headless --path . res://tests/test_median_models.tscn
& $godot --path . --resolution 960x540 res://tests/test_median_models.tscn -- "$PWD/.godot"
~~~

Blender 用米作单位，X 沿路，Y 为横向，Z 朝上。栏杆主段长 3 m，末柱单独导出。绿篱和球灌木采用 4 m 模板。export_mesh.py 在源文件中分开展示各模型之前写入临时 JSON，bake.gd 将顶点、三角索引和每面线性颜色压缩到 models/medians/*.res。

运行时 median_strip.gd 按两条边界中心线的累计距离划分重复段，插值横向位置和标高，重新计算面法线。路段、过渡带和匝道共用该过程。两种护栏共用 MedianRail 图层，路缘、土面与植被共用 MedianGreen 图层。远景沿用道路分块的可见性规则。
