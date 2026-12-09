import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_assets.dart';
import '../main_layout/kooza_main_navigation_screen.dart';

class KoozaOnboardingScreen extends StatefulWidget {
  const KoozaOnboardingScreen({super.key});

  @override
  State<KoozaOnboardingScreen> createState() => _KoozaOnboardingScreenState();
}

class _KoozaOnboardingScreenState extends State<KoozaOnboardingScreen> {
  final PageController _pageController = PageController();
  int _currentPage = 0;

  final List<Map<String, String>> _pages = [
    {
      'title': 'أهلاً بيك مع كوزة 👋',
      'subtitle': 'مساعدك الزراعي الذكي',
      'description':
          'أنا كوزة، رفيقك في الغيط والأرض.. هساعدك تفهم تربتك وتختار المحصول الصح اللي يزود إنتاجك ويحافظ على تعبك.',
      'badge': 'الرفيق الزراعي الأول 🇪🇬',
      'icon': '🌱',
    },
    {
      'title': 'اعرف أرضك بدقة 🧪',
      'subtitle': 'تحليل التربة بالذكاء الاصطناعي',
      'description':
          'دخل نسب النيتروجين والفوسفور والبوتاسيوم والحموضة، ونموذج الذكاء الاصطناعي هيحللها فوراً ويطلعلك أنسب محصول.',
      'badge': 'تكنولوجيا الذكاء الاصطناعي 🤖',
      'icon': '🌾',
    },
    {
      'title': 'ازرع صح واحصد الخير 🌾',
      'subtitle': 'توصيات وإرشادات علمية',
      'description':
          'خد نصائح دورية للري والتسميد ومكافحة الآفات، واسأل كوزة في أي وقت عن كل أسرار الزراعة الناجحة.',
      'badge': 'إنتاج أعلى وأرض أخصب 🚜',
      'icon': '🚜',
    },
  ];

  void _finishOnboarding() {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (context) => const KoozaMainNavigationScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            // Top Bar with Skip
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // App small title
                  Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white,
                          border: Border.all(color: AppColors.primary),
                        ),
                        child: ClipOval(
                          child: Image.asset(
                            AppAssets.logo,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) =>
                                const Icon(Icons.eco,
                                    size: 18, color: AppColors.primary),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'كوزة - Kouza',
                        style: TextStyle(
                          fontFamily: 'Saudi',
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primaryDark,
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: _finishOnboarding,
                    child: const Text(
                      'تخطي',
                      style: TextStyle(
                        fontFamily: 'Saudi',
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: AppColors.secondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // PageView
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _pages.length,
                onPageChanged: (index) {
                  setState(() {
                    _currentPage = index;
                  });
                },
                itemBuilder: (context, index) {
                  final page = _pages[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Kooza Big Card
                        Container(
                          width: 170,
                          height: 170,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white,
                            border:
                                Border.all(color: AppColors.primary, width: 3),
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.primary.withValues(alpha: 0.12),
                                blurRadius: 24,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          child: ClipOval(
                            child: Image.asset(
                              AppAssets.logo,
                              fit: BoxFit.contain,
                              errorBuilder: (context, error, stackTrace) =>
                                  const Icon(Icons.person,
                                      size: 80, color: AppColors.primary),
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        // Badge
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 6),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            page['badge']!,
                            style: const TextStyle(
                              fontFamily: 'Saudi',
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        // Title
                        Text(
                          page['title']!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontFamily: 'Saudi',
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                            color: AppColors.primaryDark,
                          ),
                        ),
                        const SizedBox(height: 6),
                        // Subtitle
                        Text(
                          page['subtitle']!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontFamily: 'Saudi',
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: AppColors.secondary,
                          ),
                        ),
                        const SizedBox(height: 12),
                        // Description
                        Text(
                          page['description']!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: 'Saudi',
                            fontSize: 14,
                            height: 1.5,
                            color: AppColors.textSecondary.withValues(alpha: 0.9),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            // Bottom Controls
            Padding(
              padding: const EdgeInsets.all(24.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Indicators
                  Row(
                    children: List.generate(
                      _pages.length,
                      (index) => AnimatedContainer(
                        duration: const Duration(milliseconds: 300),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: _currentPage == index ? 24 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: _currentPage == index
                              ? AppColors.primary
                              : Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ),
                  // Next / Start Button
                  ElevatedButton(
                    onPressed: () {
                      if (_currentPage < _pages.length - 1) {
                        _pageController.nextPage(
                          duration: const Duration(milliseconds: 350),
                          curve: Curves.easeInOut,
                        );
                      } else {
                        _finishOnboarding();
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 12),
                    ),
                    child: Text(
                      _currentPage == _pages.length - 1
                          ? 'ابدأ مع كوزة 🌱'
                          : 'التالي ←',
                      style: const TextStyle(
                        fontFamily: 'Saudi',
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
