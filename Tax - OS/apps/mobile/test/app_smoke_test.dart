import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taxos/app/taxos_app.dart';

void main() {
  testWidgets('starts in Arabic and uses right-to-left direction', (
    tester,
  ) async {
    await tester.pumpWidget(const TaxOSApp());

    expect(find.text('المحاسبة'), findsWidgets);
    expect(find.text('بيانات تجريبية'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.byKey(const ValueKey('nav_workspaceAccounting')))),
      TextDirection.rtl,
    );
  });

  testWidgets('opens the clients destination', (tester) async {
    await tester.pumpWidget(const TaxOSApp());

    await tester.tap(find.byKey(const ValueKey('nav_workspaceAccounting')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace_card_clients')));
    await tester.pumpAndSettle();

    expect(find.text('سجل العملاء والملفات الضريبية'), findsOneWidget);
    expect(
      find.textContaining('المحاسب المسؤول عن العميل: أحمد حسن'),
      findsOneWidget,
    );
  });

  testWidgets('switches to English and left-to-right direction', (
    tester,
  ) async {
    await tester.pumpWidget(const TaxOSApp());

    await tester.tap(find.byKey(const ValueKey('toggle_locale')));
    await tester.pumpAndSettle();

    expect(find.text('Accounting'), findsWidgets);
    expect(
      Directionality.of(tester.element(find.byKey(const ValueKey('nav_workspaceAccounting')))),
      TextDirection.ltr,
    );
  });
  testWidgets('creates a client in the local demo registry', (tester) async {
    await tester.pumpWidget(const TaxOSApp());

    await tester.tap(find.byKey(const ValueKey('nav_workspaceAccounting')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace_card_clients')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add_client')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).first, 'شركة الاختبار');
    await tester.tap(find.byKey(const ValueKey('save_client')));
    await tester.pumpAndSettle();

    expect(find.text('شركة الاختبار'), findsOneWidget);
  });

  testWidgets('opens the office tasks destination', (tester) async {
    await tester.pumpWidget(const TaxOSApp());

    await tester.tap(find.byKey(const ValueKey('nav_workspaceAccounting')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace_card_tasks')));
    await tester.pumpAndSettle();

    expect(find.text('توزيع ومتابعة مهام الفريق لكل عميل'), findsOneWidget);
  });

  testWidgets('creates a task with an assignee and optional reviewer', (
    tester,
  ) async {
    await tester.pumpWidget(const TaxOSApp());

    await tester.tap(find.byKey(const ValueKey('nav_workspaceAccounting')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace_card_tasks')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add_work_item')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('task_title')),
      'مراجعة ملف العميل',
    );
    await tester.tap(find.byKey(const ValueKey('task_reviewer')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مريم علي').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('save_work_item')));
    await tester.pumpAndSettle();

    expect(find.text('مراجعة ملف العميل'), findsOneWidget);
    expect(find.textContaining('أحمد حسن'), findsWidgets);
    expect(find.textContaining('المراجع: مريم علي'), findsOneWidget);
  });

  testWidgets('new clients are available when assigning office tasks', (
    tester,
  ) async {
    await tester.pumpWidget(const TaxOSApp());

    await tester.tap(find.byKey(const ValueKey('nav_workspaceAccounting')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace_card_clients')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add_client')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'شركة جديدة للاختبار',
    );
    await tester.tap(find.byKey(const ValueKey('save_client')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('nav_workspaceAccounting')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace_card_tasks')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add_work_item')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('task_client')));
    await tester.pumpAndSettle();

    expect(find.text('شركة جديدة للاختبار'), findsOneWidget);
    await tester.tap(find.text('شركة جديدة للاختبار').last);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('task_title')),
      'مهمة للعميل الجديد',
    );
    await tester.tap(find.byKey(const ValueKey('save_work_item')));
    await tester.pumpAndSettle();

    expect(find.text('مهمة للعميل الجديد'), findsOneWidget);
    expect(find.text('شركة جديدة للاختبار'), findsOneWidget);
  });

  testWidgets(
    'archiving a client preserves its task history and allows restore',
    (tester) async {
      await tester.pumpWidget(const TaxOSApp());

      await tester.tap(find.byKey(const ValueKey('nav_workspaceAccounting')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace_card_clients')));
      await tester.pumpAndSettle();

      final clientTile = find.byKey(const ValueKey('client_demo-1'));
      expect(clientTile, findsOneWidget);
      await tester.tap(
        find.descendant(
          of: clientTile,
          matching: find.byType(PopupMenuButton<String>),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('أرشفة العميل').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('أرشفة العميل').last);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('client_demo-1')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('client_filter_archived')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('client_demo-1')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('nav_workspaceAccounting')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace_card_tasks')));
      await tester.pumpAndSettle();
      expect(find.text('مراجعة إقرار القيمة المضافة'), findsOneWidget);
      expect(find.text('شركة النور للتجارة'), findsOneWidget);
    },
  );
}
