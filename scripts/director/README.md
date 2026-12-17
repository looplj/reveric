# 导演台道具生成

运行时只读取打包的 GLB、缩略图和生成的 Dart 目录。建模脚本使用米制右手坐标，Y 向上，正面朝 +Z。导出器将几何转到 Blender 的 Z 轴朝上坐标系，保存 glTF 时转回，按实际边界框居中并落地。

## 重新生成

使用 Blender 5.3.1 和 Python 3，在仓库根目录运行。下例的 `blender` 指 Blender 可执行文件。后台进程使用出厂设置，不连接正在编辑的场景。

```sh
blender --background --factory-startup --python-exit-code 1 --python scripts/director/export.py -- build/director-props
python3 scripts/director/install.py build/director-props
fvm flutter test --no-pub test/shared/director/prop_catalog_test.dart
```

导出后可在输出目录检查每类 JSON、GLB 和前后视角 PNG。已有完整输出时，可在导出命令的最后追加一个或多个模块名，例如 `transit buildings`，只更新这些类别。安装时需要全套类别清单。

在 macOS 上使用真实 GPU 验证模型解码、尺寸、改色与细节切换。运行测试时为 `DIRECTOR_ACCEPTANCE_DIR` 指定可写的绝对路径即可保留各模型渲染帧。

```sh
fvm flutter test --no-pub -d macos integration_test/director_props_test.dart
```

## 添加道具

1. 在同类模块的 `build(model)` 中调用 `m = model('id', '中文名', 'English name', '搜索词 keywords', supports=[0.45])`。已有 ID 会出现在用户工程中，请保持稳定。新增类别时同步登记 `export.py` 和 `install.py` 的分类信息。
2. 使用 `geometry.py` 的几何工具组合细节。长方体、柱体以中心定位，球体参数为三个半径。旋转使用弧度，颜色使用 0xRRGGBB。支撑面填写建模时的实际 Y 坐标，没有支撑面可省略。
3. 导出器通过 Blender 统一检查网格、三角化、重算法线、校验材质和尺寸，并为至少 900 个三角形的物体生成简化网格。远景 GLB 打包为 `.glb.lod`，避免被当成独立道具。运行时按照相机投影尺寸在两套网格之间切换。
4. 安装脚本写入模型资源、检索词、双语文案、分类映射和 `stock.dart`，保留手工维护的原始模型。不要直接修改生成区。重新运行目录测试以检查资源与登记的一致性。

已有 GLB 也可在导演台的道具面板选择「本机 GLB」导入。支持 32 MiB 以内、资源内嵌的静态三角网格。工程保存内容摘要和尺寸。跨设备使用时，在目标设备导入同一原文件以恢复引用。
