import 'dart:async';
import 'dart:ui';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import '../repositories/app_data_store.dart';
import 'profile_table.dart';
import '../utils/icon_picker.dart';

class GlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final Widget? leading;
  final List<Widget>? actions;
  final Color baseColor;
  final double elevation;

  /// Управляет обработчиком тапа по иконке профиля.
  /// При `false` иконка рисуется, но `onTap` отсутствует —
  /// используется на самом `ProfileTable`, чтобы избежать
  /// рекурсивного push.
  final bool enableProfileNavigation;

  /// Показывать имя текущего профиля под заголовком.
  final bool showProfileName;

  /// Перехват тапа по иконке профиля. Если задан — используется вместо
  /// стандартного push `ProfileTable` (например, чтобы экран успел
  /// дописать pending-настройки). `null` — прежнее поведение.
  final Future<void> Function()? onProfileTap;

  const GlassAppBar({
    super.key,
    required this.title,
    this.leading,
    this.actions,
    required this.baseColor,
    this.elevation = 0,
    this.showProfileName = false,
    this.enableProfileNavigation = true,
    this.onProfileTap,
  });

  /// Иконка-заглушка: используется, если пользовательская иконка
  /// не загрузилась или ассет `assets/icon/icon.png` недоступен.
  Widget _fallbackIcon(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        Icons.fitness_center,
        size: 20,
        color: colorScheme.onSurface.withAlpha(160),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = Provider.of<AppDataStore>(context, listen: true);
    final profile = store.currentProfile;
    final iconPath = profile?.iconPath;
    final fullPath = resolveIconPath(iconPath);
    final colorScheme = Theme.of(context).colorScheme;

    Widget buildIcon() {
      if (fullPath != null && File(fullPath).existsSync()) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.file(
            File(fullPath),
            width: 36,
            height: 36,
            fit: BoxFit.cover,
            gaplessPlayback: false,
            errorBuilder: (_, _, _) => _fallbackIcon(context),
          ),
        );
      }
      return Image.asset(
        'assets/icon/icon.png',
        width: 36,
        height: 36,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _fallbackIcon(context),
      );
    }

    final canPop = ModalRoute.of(context)?.canPop ?? false;

    final profileIcon = Padding(
      padding: const EdgeInsets.all(4.0),
      child: GestureDetector(
        key: const Key('glassAppBar_profileButton'),
        onTap: onProfileTap != null
            ? () => unawaited(onProfileTap!())
            : (enableProfileNavigation
                  ? () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const ProfileTable()),
                      );
                    }
                  : null),
        child: buildIcon(),
      ),
    );

    final effectiveLeading =
        leading ??
        (canPop
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: const Key('glassAppBar_backButton'),
                    icon: const Icon(Icons.arrow_back),
                    tooltip: 'Назад',
                    onPressed: () => Navigator.maybePop(context),
                  ),
                  profileIcon,
                ],
              )
            : profileIcon);

    final Widget titleWidget = showProfileName && profile != null
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(title),
              Text(
                profile.name,
                style: TextStyle(
                  fontSize: 11,
                  color: colorScheme.onSurface.withAlpha(160),
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          )
        : Text(title);

    final gradient = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: [baseColor.withAlpha(150), baseColor.withAlpha(40)],
    );

    return ClipRRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          decoration: BoxDecoration(
            gradient: gradient,
            boxShadow: [
              BoxShadow(
                color: colorScheme.surface.withAlpha(180),
                blurRadius: 8,
                offset: const Offset(0, -2),
              ),
              BoxShadow(
                color: colorScheme.shadow.withAlpha(40),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
            border: Border(
              bottom: BorderSide(
                color: colorScheme.outlineVariant.withAlpha(80),
                width: 0.5,
              ),
            ),
          ),
          child: AppBar(
            title: titleWidget,
            leading: effectiveLeading,
            leadingWidth: canPop ? 104 : null,
            actions: actions,
            backgroundColor: Colors.transparent,
            elevation: elevation,
            centerTitle: true,
            foregroundColor: colorScheme.onSurface,
          ),
        ),
      ),
    );
  }

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);
}
