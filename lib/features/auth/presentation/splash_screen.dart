import 'package:flutter/material.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/shared/widgets/travla_logo.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _backgroundFade;
  late final Animation<double> _wordmarkFade;
  late final Animation<Offset> _wordmarkSlide;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    );
    _backgroundFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0, .4, curve: Curves.easeOut),
    );
    _wordmarkFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(.26, .86, curve: Curves.easeOut),
    );
    _wordmarkSlide = Tween<Offset>(begin: const Offset(0, .3), end: Offset.zero)
        .animate(
          CurvedAnimation(
            parent: _controller,
            curve: const Interval(.24, .9, curve: Curves.easeOutCubic),
          ),
        );
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.forest950,
      body: Stack(
        fit: StackFit.expand,
        children: [
          FadeTransition(
            opacity: _backgroundFade,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        AppColors.forest950,
                        Color(0xFF07523B),
                        AppColors.forest900,
                        Color(0xFF031F17),
                      ],
                      stops: [0, .4, .73, 1],
                    ),
                  ),
                ),
                Positioned(
                  top: -165,
                  right: -135,
                  child: _GlowCircle(
                    size: 360,
                    color: AppColors.forest600.withValues(alpha: .18),
                  ),
                ),
                Positioned(
                  bottom: -210,
                  left: -180,
                  child: _GlowCircle(
                    size: 430,
                    color: AppColors.orange.withValues(alpha: .055),
                  ),
                ),
              ],
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 30, 28, 24),
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Image.asset(
                            'assets/brand/travla-mark-white.png',
                            width: 150,
                            height: 150,
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.high,
                            semanticLabel: 'Travla road logo',
                          ),
                          const SizedBox(height: 14),
                          FadeTransition(
                            opacity: _wordmarkFade,
                            child: SlideTransition(
                              position: _wordmarkSlide,
                              child: const TravlaLogo(onDark: true, width: 205),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(
                    width: 126,
                    child: LinearProgressIndicator(
                      minHeight: 2,
                      color: AppColors.orange,
                      backgroundColor: Color(0xFF345A4D),
                      borderRadius: BorderRadius.all(Radius.circular(20)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Powered by Nicheworks',
                    style: TextStyle(
                      color: Color(0xFF86A99C),
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GlowCircle extends StatelessWidget {
  const _GlowCircle({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 58),
      ),
    );
  }
}
