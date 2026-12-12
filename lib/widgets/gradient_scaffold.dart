import 'package:material_ui/material_ui.dart';
import '../theme/app_colors.dart';

class GradientScaffold extends StatelessWidget {
  final PreferredSizeWidget? appBar;
  final Widget body;
  final bool resizeToAvoidBottomInset;
  final FloatingActionButton? floatingActionButton;
  final Widget? drawer;

  const GradientScaffold({
    super.key,
    this.appBar,
    required this.body,
    this.resizeToAvoidBottomInset = true,
    this.floatingActionButton,
    this.drawer,
  });

  @override
  Widget build(BuildContext context) {    
    return Scaffold(
      appBar: appBar,
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      floatingActionButton: floatingActionButton,
      drawer: drawer,
      body: Container(
        decoration: BoxDecoration(
          gradient: AppColors.of(context).scaffoldGradient,
        ),
        child: body,
      ),
    );
  }
}