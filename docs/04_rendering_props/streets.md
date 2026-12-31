# 上海风格街道设施

在主场景选中普通道路，打开设施面板的路灯页，调整侧别、间距、排列、杆高和路口避让后应用。灯杆高度通过纵向缩放适配。没有覆盖参数时，路面宽度小于 11 m 的支路使用 6 m 短臂灯，间距 24 m，其余采用 9 m 弯臂灯，间距 30 m。自定义参数跟随路段的 props.lamps 保存和撤销。旧存档没有该字段时使用自动配置。

## 美术依据与取舍

- [上海市交通委对第四代路名牌的说明](https://jtw.sh.gov.cn/jyjabljg/20231112/3594339dec46497e9dbe695946e6ed0a.html)介绍了蓝底白字、方向和门牌号。采用双面长方牌，参考[上海合杆整治实施意见](https://www.shanghai.gov.cn/nw12344/20200813/0001-12344_55661.html)，在有人行横道的路口把路名牌挂在附近灯杆上。信号灯继续使用独立信号杆。
- 路名和门牌号是游戏美术示例。世界 +X 向东，+Z 向南。按路段朝向和位置选择四套固定贴图，对角线方向不挂标有正东、正南等方向的牌面。独立立杆版 street_sign.res 供场景手工放置。程序生成使用 street_plate 系列。
- [上海道路、公共广场等废物箱配置导则（2023版）](https://www.shanghai.gov.cn/gwk/search/content/8ed278f4-e75c-45bf-b33c-663df742a1b7)用于确定可回收物和干垃圾的双分类设计及过街口附近的布置。简易投口箱为 950 × 380 × 1000 mm，面向步行侧，近景含分类图形和中英文。
- [上海道路禁车柱与分隔栏杆整治通知](https://www.shanghai.gov.cn/gwk/search/content/f13615b206864935bef0bea364d8c9b6)用于确定直径 114 mm 的灰色圆柱、顶帽槽口和宽 30 mm 的荧光黄色反光膜。柱高 800 mm 是美术参数。材质表现白天颜色。
- 主场景沿用原先关闭行道树的选择，street_facilities 和 vegetation 在 SidewalkPropBuilder 上分别配置。街具只沿普通道路的附属人行道布置，避开独立步道、窄路侧和路口内部。禁车柱和废物箱要求相邻路口开启人行横道，箱体及禁车柱避开桥面。没有增加碰撞体、可交互垃圾收集系统或实时照明光源。

以上按游戏需求近似，未进行现实工程合规审查。

## 信号灯与路口图

选中路口，按 J 打开路口图，或从红绿灯面板进入。顶部显示运行中的相位和剩余时间。相位标签、地图和右侧车道指令编辑的是当前草稿，点「保存方案」后生效。路口图和红绿灯面板共用草稿，检查器也可以只保存当前相位。增删或复制相位后需保存整套方案。

- 默认点车道或斑马线只选择对象。开启「点按切灯」后，点击直接切换当前相位的停放指令。方形表示停车，圆形表示放行，菱形表示进入待行区。进入导向连线时会关闭点按切灯。
- 「全停」「全放」只处理所选进口的同类车道，行人过街单独设置。有效待行区可以逐车道选择「只进区」，并在另一相位放行。待行区和停车线等几何调整仍由道路编辑处理。
- 「复制相位」把当前配时和车道指令复制到末尾。仅复用绿灯、黄灯、全红的时长时，使用「复制时长」「粘贴时长」。两个面板共用这组时长。

新版模型参考用户提供的两张信号灯照片。银边灯箱、遮阳罩、暗窗、背夹、变截面悬臂和斜撑位于 models/streets/source/signals，初版保存在 v1。灯箱近景 1624 个三角形，远景 176 个。灯头按车道中心布置，悬臂从杆根向外延伸。专用左转和右转箭头随车道标线变化，自动车道设有左转待行区时也显示左箭头。直行及混合车道保留圆灯。

机动车灯的中窗与黄灯共用位置。红灯、绿灯按车道距下一次实际变灯的时间向上取整显示 01–99 秒。连续同色相位合并计算，跳过零时长。常亮、超过 99 秒、进区或黄灯时不显示数字。控制器按模拟时间计算变灯时刻，暂停与倍速都跟随模拟。只有发生变化的路口需要重新读取车道灯态。灯色和数字在同一张单面网格上由 signal_led.gdshader 绘制，所有灯共用时钟，远景淡出点阵细节。

## 资产与再生成

资产位于 models/streets，source 由 .gdignore 隔离。lamps、signals、furniture、signs 四组均保留 01_concept.svg、02_block.blend、03_high.blend、04_low.blend、05_coating.png、05_textured.blend 和 06_shaded.blend。静态模型省略骨架，动态灯色由 TrafficLightSystem 控制。粗模、高模和低模分别按设计尺寸构建，低模用简化截面和独立拓扑，未将高模法线烘进低模。涂层纹理用 Blender 生成，路名图集由离线文字脚本绘制。重跑生成脚本会覆盖对应阶段，请先保存手改版本。

使用 Blender 5.3.1 和 Godot 4.7.2，在项目根目录执行。路牌脚本用 PowerShell 7、System.Drawing、Noto Sans SC 和 Arial。废物箱文字默认使用 Windows 的 simhei.ttf，可用 ROADBUILDER_LABEL_FONT 指定中文字体路径。

~~~powershell
$blender = 'E:/steam/steamapps/common/Blender/blender.exe'
$godot = 'E:/steam/steamapps/common/Godot Engine/godot.windows.opt.tools.64.exe'
foreach ($script in 'lamps/lamps.py','signals/build.py','furniture/build.py','signs/build.py') {
    & $blender -b --factory-startup --python-exit-code 1 -P "models/streets/source/$script"
    if ($LASTEXITCODE -ne 0) { throw $script }
}
& $godot --headless --path . --script res://models/streets/source/bake.gd
~~~

finish.py 导出临时 mesh.json，按 Blender (X,Y,Z) 到 Godot (X,Z,-Y) 转换，保留法线、颜色、金属度和粗糙度。bake.gd 导出压缩资源，可在命令末尾加 -- furniture 仅烘焙该组。所有运行时网格均无需 Blender。

## 性能和验收

街具以 128 m 分块按类型、LOD 批量绘制。运行时使用背面剔除、道路可见分块、实例距离分级和滞回，路灯在约 76 m 切换简模，废物箱和禁车柱在约 24 m 切换简模。禁车柱 68 m、标牌与箱体 100 m、路灯 360 m 后隐藏。信号灯的灯壳和杆使用 ArrayMesh 索引 LOD，动态灯面 320 m 后隐藏，俯视状态提示保留至 900 m。

主场景缓存每条路已打包的实例数据。路网发布新曲线、更换路灯设置或切换横道时刷新受影响的分块。放置和上传分别按时间预算分帧执行，每轮放置上限 12000 个，分块合并及单路段处理仍可能超过单次预算。

~~~powershell
& $godot --headless --path . res://tests/test_street_facilities.tscn
& $godot --headless --path . --script res://tests/test_signal_models.gd
& $godot --headless --path . res://tests/test_signal_controls.tscn
& $godot --headless --path . res://tests/test_junction_map.tscn
& $godot --headless --path . res://tests/test_sidewalk_hud.tscn
& $godot --headless --path . res://tests/bench_street_facilities.tscn
& $godot --path . --resolution 1152x648 res://tests/test_street_facilities.tscn -- "$PWD/.godot"
~~~

基准使用 320 条合成直路，比较清空重建、重复刷新和单路段变化，排除道路网格构建和实际 GPU 绘制。最后一条命令在独立测试场景渲染主路、路口、支路、路名牌与街具，输出各视角 GPU 时间中位数。为了稳定复现，截图场景将机动车倒计时固定在 05 秒。信号控制测试则通过实际编辑器验证保存、暂停和恢复后的灯态与计时。

### 直行待行区电子牌

在车道设置中选择直行待行区后，对应机动车灯头旁会挂一块 1.12 m 方牌。牌体跨相位保留，显示状态取自同一条车道的信号。允许进入待行区时主灯保留红色，牌面全绿，车辆仍须在内停止线停车。直行绿灯正常放行时牌面熄灭，不显示文字。黄灯、红灯及全红时全牌红字，信号关闭时熄屏。左转待行区仍沿用灯下指示条。

单个牌体使用一个表面，近景 118、远景 38 个三角面。两幅三行字共用灰度图集，灯态变化仅更新实例参数。静态吊架不需要骨架。分阶段 Blender 源文件及字图在 `models/streets/source/wait_board/`。重新生成时可直接用现有字图，改字时先运行同目录的 lettering.ps1（Windows 微软雅黑）。

~~~powershell
& $blender -b --factory-startup --python-exit-code 1 -P models/streets/source/wait_board/build.py
& $godot --headless --path . --script res://models/streets/source/bake.gd -- wait_board
~~~

街道测试场景另输出 wait_allow.png、wait_stop.png 和 wait_dark.png，使用固定车道状态复现三种牌面。

### 人车比例对照

以米建模。悬臂横梁平直段相对杆底 6.65 m，机动车灯下沿 5.57 m，待行牌下沿 5.52 m。人行灯下沿距杆底 2.10 m，有人行道时两侧分别计入路缘高差。高度区间参考 [GB 14886-2016 第 7.5 节](https://gf.cabr-fire.com/m/article-56764.htm)，坡道与桥下净空仍需按场景检查。

轿车 Blender 源文件在 source/sedan，按 4.616 × 1.86 × 1.50 m 制作，导出后归一化，SimView 按车辆编号设置实例尺寸。沿用单个 MultiMesh。执行该目录 build.py 后以 bake.gd -- sedan 重建。街道测试截图 scale 和 scale_curb 使用游戏内行人及车辆实例，分别从路口和路缘观察。
