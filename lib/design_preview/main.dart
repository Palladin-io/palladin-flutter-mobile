import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../core/theme/app_colors.dart';
import '../core/theme/app_spacing.dart';
import '../core/widgets/accent_button.dart';
import '../core/widgets/app_screen.dart';
import '../core/widgets/app_segmented_control.dart';
import '../core/widgets/approve_action_button.dart';
import '../core/widgets/brand_tab_indicator.dart';
import '../core/widgets/primary_button.dart';
import '../core/widgets/status_badge.dart';
import '../core/widgets/warning_zone.dart';

// Separate entry point: no application bootstrap, repositories or session.
void main() => runApp(const MobileDesignPreview());

class MobileDesignPreview extends StatefulWidget {
  const MobileDesignPreview({super.key});

  @override
  State<MobileDesignPreview> createState() => _MobileDesignPreviewState();
}

class _MobileDesignPreviewState extends State<MobileDesignPreview> {
  bool dark = false;
  bool approved = false;
  int segment = 0;

  @override
  Widget build(BuildContext context) {
    final brightness = dark ? Brightness.dark : Brightness.light;
    final foreground = AppColors.onSurface(brightness);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: brightness,
        textTheme: GoogleFonts.interTextTheme(
          ThemeData(brightness: brightness).textTheme,
        ),
        colorScheme: brightness == Brightness.light
            ? const ColorScheme.light(
                primary: AppColors.brandRed,
                error: AppColors.brandRed,
                surface: AppColors.lightSurface,
                onSurface: AppColors.darkBackground,
                onPrimary: AppColors.onBrandRed,
              )
            : const ColorScheme.dark(
                primary: AppColors.brandRed,
                error: AppColors.brandRed,
                surface: AppColors.darkSurface,
              ),
      ),
      home: Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: DefaultTabController(
              length: 3,
              child: AppScreen.titled(
                title: 'Mobile · podgląd stylu',
                subtitle: 'Lokalne dane demonstracyjne',
                actions: [
                  IconButton(
                    tooltip: dark ? 'Jasny motyw' : 'Ciemny motyw',
                    icon: Icon(dark ? Icons.light_mode : Icons.dark_mode),
                    onPressed: () => setState(() => dark = !dark),
                  ),
                ],
                body: Column(
                  children: [
                    TabBar(
                      labelColor: foreground,
                      indicator: BrandTabIndicator(color: foreground),
                      indicatorSize: TabBarIndicatorSize.tab,
                      indicatorPadding: const EdgeInsets.all(AppSpacing.xs),
                      tabs: const [
                        Tab(text: 'Szczegóły'),
                        Tab(text: 'Dostęp'),
                        Tab(text: 'Komponenty'),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        children: [
                          _page([
                            _card(brightness, [
                              const ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(Icons.smart_toy_outlined),
                                title: Text('Asystent demonstracyjny'),
                                subtitle: Text('Przykładowy agent'),
                              ),
                              Wrap(
                                spacing: AppSpacing.chipGap,
                                runSpacing: AppSpacing.chipGap,
                                children: [
                                  StatusBadge(
                                    label: approved ? 'Aktywny' : 'Oczekuje',
                                    color: approved
                                        ? AppColors.positiveAccent
                                        : AppColors.premium(brightness),
                                  ),
                                  StatusBadge(
                                    label: 'Osobisty',
                                    color: foreground,
                                  ),
                                ],
                              ),
                            ]),
                            _card(brightness, const [
                              Text(
                                'Zasób',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                              SizedBox(height: AppSpacing.innerGap),
                              Text('Dokumentacja · środowisko demonstracyjne'),
                            ]),
                            ApproveActionButton(
                              label: approved
                                  ? 'Zatwierdzono'
                                  : 'Zatwierdź dostęp',
                              onPressed: approved
                                  ? null
                                  : () => setState(() => approved = true),
                            ),
                            AccentButton(
                              label: 'Zresetuj przykład',
                              onPressed: () => setState(() => approved = false),
                            ),
                          ]),
                          _page([
                            const WarningZone(
                              title: 'Uwaga',
                              message:
                                  'To podgląd komponentów. Zmiany dotyczą wyłącznie danych demonstracyjnych.',
                            ),
                            ApproveActionButton(
                              label: 'Zatwierdź dostęp',
                              onPressed: () => setState(() => approved = true),
                            ),
                            ApproveActionButton(
                              label: 'Niedostępne',
                              onPressed: null,
                            ),
                            const ApproveActionButton(
                              label: 'Zatwierdzanie',
                              onPressed: null,
                              isLoading: true,
                            ),
                          ]),
                          _page([
                            _card(brightness, [
                              Wrap(
                                spacing: AppSpacing.chipGap,
                                runSpacing: AppSpacing.chipGap,
                                children: [
                                  const StatusBadge(
                                    label: 'Aktywny',
                                    color: AppColors.positiveAccent,
                                  ),
                                  StatusBadge(
                                    label: 'Oczekuje',
                                    color: AppColors.premium(brightness),
                                  ),
                                  const StatusBadge(
                                    label: 'Cofnięty',
                                    color: AppColors.brandRed,
                                  ),
                                  StatusBadge(
                                    label: 'Wygasł',
                                    color: AppColors.onSurfaceMuted(brightness),
                                  ),
                                ],
                              ),
                            ]),
                            AppSegmentedControl<int>(
                              value: segment,
                              options: const [
                                AppSegment(value: 0, label: 'Wpisy'),
                                AppSegment(value: 1, label: 'Skarbce'),
                              ],
                              onChanged: (value) =>
                                  setState(() => segment = value),
                            ),
                            PrimaryButton(
                              label: 'Zapisz zmiany',
                              onPressed: () {},
                            ),
                            AccentButton(label: 'Edytuj', onPressed: () {}),
                            ApproveActionButton(
                              label: 'Zatwierdź dostęp',
                              onPressed: () {},
                            ),
                          ]),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _page(List<Widget> children) => ListView.separated(
    padding: const EdgeInsets.all(AppSpacing.screenH),
    itemCount: children.length,
    separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.section),
    itemBuilder: (_, index) => children[index],
  );

  Widget _card(Brightness brightness, List<Widget> children) => Container(
    padding: const EdgeInsets.all(AppSpacing.cardPadding),
    decoration: BoxDecoration(
      color: AppColors.cardFill(brightness),
      border: Border.all(color: AppColors.cardBorder(brightness)),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );
}
