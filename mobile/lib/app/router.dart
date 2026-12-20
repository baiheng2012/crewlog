import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/reports/report_edit_page.dart';
import '../features/reports/report_list_page.dart';
import '../features/settings/settings_page.dart';

import '../features/reports/conflict_page.dart';

/// 路由放在 Provider 里：每个 ProviderScope（每个测试）拿到全新的路由实例
final routerProvider = Provider<GoRouter>(
  (ref) => GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const ReportListPage(),
        routes: [
          // 'reports/new' 必须写在 'reports/:id' 前面，否则 new 会被当成 id
          GoRoute(
            path: 'reports/new',
            builder: (context, state) => const ReportEditPage(),
          ),
          GoRoute(
            path: 'reports/:id/conflict',
            builder: (context, state) => ConflictPage(reportId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: 'reports/:id',
            builder: (context, state) =>
                ReportEditPage(reportId: state.pathParameters['id']),
          ),
          GoRoute(
            path: 'settings',
            builder: (context, state) => const SettingsPage(),
          ),
        ],
      ),
    ],
  ),
);