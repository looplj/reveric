// 职责: 应用级别编译期常量（版本号、功能开关、产品线、匿名上报地址、反馈渠道、匿名诊断公共头）
// 关联文件:
//   lib/shared/providers/trace_providers.dart
//   lib/shared/providers/anonymous_reporting_providers.dart
//   lib/shared/logger/startup_failure_reporter.dart
//   lib/shared/widgets/ai/chat/feedback_dialog.dart
//   release.sh (版本号同步)
//

/// 应用版本号。
/// 与 pubspec.yaml 的 version 字段保持同步，由 release.sh 一同更新。
/// 供需要同步获取版本号的场景使用（如匿名上报），避免 PackageInfo 异步调用。
const appVersion = '0.10.8';

/// 匿名 Agent 诊断服务根地址。
const anonymousReportingBaseUrl = 'https://anonymous-api.reveric.app';

/// 绕过 Outbox 的启动、崩溃诊断接收地址。为空时仅保留本地诊断。
const startupFailureReportingUrl =
    '$anonymousReportingBaseUrl/v1/analysis/request-errors';

/// 公开仓库地址，供关于页展示项目主页。
const revericGitHubRepoUrl = 'https://github.com/looplj/reveric';

/// 社区群目录由后端公开提供。
const communityGroupsUrl = '$anonymousReportingBaseUrl/v1/community/groups';

/// 加载远程群列表期间、或加载失败时显示的内置 QQ 群。
const revericQqGroupJoinUrl = 'https://qm.qq.com/q/CqdYioTxUA';
const revericQqGroupNumber = '301656164';

/// 技能广场只读取公开链接目录，导入沿用各来源平台的现有流程。
const revericSkillsCatalogUrl =
    'https://raw.githubusercontent.com/looplj/reveric-skills/main/catalog.json';

/// 插件市场官方索引地址，由 Cloudflare R2 分发。
const revericPluginMarketplaceIndexUrl =
    'https://downloads.reveric.app/plugins/index.json';

/// AGPLv3 第 7 条附加条款要求修改版保留的作者署名，与 NOTICES 保持一致，不做本地化。
const revericAttribution = 'Based on Reveric by looplj.';

/// 接收用户通过邮件私下发送的反馈与诊断文件。
const revericFeedbackEmail = 'bababaa261@gmail.com';

/// 用户主动提交日志与会话的诊断入口，与匿名事件上报使用同一服务。
const diagnosticsBaseUrl = anonymousReportingBaseUrl;

/// 构思画布的 UI、工具与内置技能入口；不影响视频制作画布。
const ideationCanvasEnabled = bool.fromEnvironment(
  'ENABLE_IDEATION_CANVAS',
  defaultValue: false,
);
