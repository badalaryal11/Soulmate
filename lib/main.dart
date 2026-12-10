import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:app_links/app_links.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'presentation/screens/home_screen.dart';
import 'presentation/screens/login_screen.dart';
import 'presentation/screens/match_screen.dart';
import 'presentation/screens/reset_password_screen.dart';
import 'presentation/screens/chat_screen.dart';
import 'presentation/providers/theme_provider.dart';
import 'presentation/providers/notification_provider.dart';
import 'presentation/providers/chat_provider.dart';
import 'presentation/widgets/in_app_notification_overlay.dart';
import 'core/di/service_locator.dart';
import 'core/theme/app_theme.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'presentation/providers/current_user_provider.dart';
import 'presentation/providers/profile_management_provider.dart';
import 'presentation/providers/match_provider.dart';
import 'presentation/providers/discovery_provider.dart';
import 'presentation/providers/likes_provider.dart';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'firebase_options.dart';


@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  debugPrint('Handling background push message: ${message.messageId}');
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Enable HTTP fetching for Google Fonts to ensure new fonts like Lobster load correctly
  GoogleFonts.config.allowRuntimeFetching = true;

  PaintingBinding.instance.imageCache.maximumSizeBytes =
      50 * 1024 * 1024; // 50MB Cache

  // Lock orientation to portrait only
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // Enable edge-to-edge mode (moved from SplashScreen)
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  try {
    await dotenv.load(fileName: ".env");
  } catch (e) {
    debugPrint("Error loading .env file: $e");
  }

  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

    // await FirebaseAppCheck.instance.activate(
    //   providerAndroid: kDebugMode
    //       ? const AndroidDebugProvider()
    //       : const AndroidPlayIntegrityProvider(),
    //   providerApple: const AppleDeviceCheckProvider(),
    // );

    // Configure Firestore cache to prevent unbounded local storage growth
    FirebaseFirestore.instance.settings = const Settings(
      persistenceEnabled: true,
      cacheSizeBytes: 40 * 1024 * 1024, // 40MB cache limit
    );
  } catch (e) {
    debugPrint("Firebase initialization error: $e");
  }

  runApp(const SoulmateApp());
}

class SoulmateApp extends StatefulWidget {
  const SoulmateApp({super.key});

  @override
  State<SoulmateApp> createState() => _SoulmateAppState();
}

class _SoulmateAppState extends State<SoulmateApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSubscription;
  StreamSubscription<Map<String, dynamic>>? _localTapSubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initDeepLinks();
    _initNotificationNavigation();

    // Initialize notifications after the app is mounted to prevent
    // blocking the splash screen with permission dialogs.
    Future.microtask(() {
      ServiceLocator.notificationRepository.initialize();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Pre-cache critical application assets
    precacheImage(
      const AssetImage('assets/images/logo_transparent.png'),
      context,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _linkSubscription?.cancel();
    _localTapSubscription?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    switch (state) {
      case AppLifecycleState.paused:
        // App is fully backgrounded — schedule re-engagement notification
        debugPrint(
          'App lifecycle: paused — scheduling re-engagement notification',
        );
        SharedPreferences.getInstance()
            .then((prefs) {
              final engagementEnabled =
                  prefs.getBool('notifications_engagement') ?? true;
              if (engagementEnabled) {
                ServiceLocator.notificationRepository.scheduleNotification(
                  id: 99,
                  title: "It's busy tonight! 🔥",
                  body: "Hop on to find your match before they're gone.",
                  delay: const Duration(hours: 2),
                );
              }
            })
            .catchError((e) {
              debugPrint('Error scheduling engagement notification: $e');
            });
        break;
      case AppLifecycleState.inactive:
        // Brief interruption (status bar, phone call, etc.) — do nothing
        debugPrint('App lifecycle: inactive');
        break;
      case AppLifecycleState.resumed:
        debugPrint('App lifecycle: resumed — resources active');
        ServiceLocator.notificationRepository.cancelNotification(99);
        // Restore match data after lifecycle transition so the list
        // is never empty when the user returns to the app.
        try {
          final ctx = _navigatorKey.currentContext;
          if (ctx != null) {
            final matchProvider = Provider.of<MatchProvider>(
              ctx,
              listen: false,
            );
            // Instantly surface cached data if in-memory list was wiped
            matchProvider.restoreFromCacheIfNeeded();
            // Then refresh from the network in the background
            matchProvider.loadMatches();
          }
        } catch (e) {
          debugPrint('Error restoring matches on resume: $e');
        }
        break;
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        debugPrint('App lifecycle: $state');
        break;
    }
  }

  Future<void> _initDeepLinks() async {
    _appLinks = AppLinks();

    // Check initial link
    try {
      final Uri? initialLink = await _appLinks.getInitialLink();
      if (initialLink != null) {
        _handleDeepLink(initialLink);
      }
    } catch (e) {
      debugPrint('Error getting initial link: $e');
    }

    // Listen for new links
    _linkSubscription = _appLinks.uriLinkStream.listen(
      (Uri? uri) {
        if (uri != null) {
          _handleDeepLink(uri);
        }
      },
      onError: (err) {
        debugPrint('Deep link error: $err');
      },
    );
  }

  void _handleDeepLink(Uri uri) {
    // Check if it's a reset password link
    // Firebase sends link like: https://.../?link=https://.../?mode=resetPassword&oobCode=...
    debugPrint('Received Deep Link: $uri');

    // Simple parsing logic: looks for oobCode and mode=resetPassword
    String? oobCode = uri.queryParameters['oobCode'];
    String? mode = uri.queryParameters['mode'];

    // If wrapped in a dynamic link, parameters might be inside the 'link' param
    if (uri.queryParameters.containsKey('link')) {
      final innerUri = Uri.parse(uri.queryParameters['link']!);
      oobCode ??= innerUri.queryParameters['oobCode'];
      mode ??= innerUri.queryParameters['mode'];
    }

    if (mode == 'resetPassword' && oobCode != null) {
      // Navigate to Reset Password Screen
      // Use a slight delay to ensure the app is ready if verified on cold start
      Future.delayed(const Duration(milliseconds: 500), () {
        _navigatorKey.currentState?.push(
          MaterialPageRoute(
            builder: (context) => ResetPasswordScreen(oobCode: oobCode!),
          ),
        );
      });
    }
  }

  void _initNotificationNavigation() {
    FirebaseMessaging.onMessageOpenedApp.listen(_handlePushNavigation);
    FirebaseMessaging.instance.getInitialMessage().then((message) {
      if (message != null) {
        _handlePushNavigation(message);
      }
    });
    _localTapSubscription = ServiceLocator.notificationRepository.notificationTaps
        .listen(_handlePushDataNavigation);
  }

  Future<void> _handlePushNavigation(RemoteMessage message) async {
    await _handlePushDataNavigation(message.data);
  }

  void _navigateToHomeMatchesTab() {
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    if (!HomeScreen.switchToTabIfMounted(1)) {
      _navigatorKey.currentState?.push(
        MaterialPageRoute(
          builder: (context) => const HomeScreen(initialTab: 1),
        ),
      );
    }
  }

  Future<void> _handlePushDataNavigation(Map<String, dynamic> data) async {
    final type = (data['type'] ?? '').toString().trim().toLowerCase();
    if (type == 'like') {
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _navigateToHomeMatchesTab();
      });
      return;
    }

    if (type != 'message' && type != 'match') return;

    final chatId = (data['chatId'] ?? '').toString().trim();
    final currentUid = ServiceLocator.authRepository.currentUser?.uid;

    // Avoid pushing a duplicate ChatScreen if the user is already viewing it.
    final navContext = _navigatorKey.currentContext;
    if (type == 'message' && chatId.isNotEmpty && navContext != null) {
      final activeChatId = Provider.of<NotificationProvider>(
        navContext,
        listen: false,
      ).activeChatId;
      if (activeChatId == chatId) return;
    }

    String otherUserId = (data['senderId'] ?? data['matcherUserId'] ?? '')
        .toString()
        .trim();
    if (otherUserId.isEmpty && currentUid != null && chatId.isNotEmpty) {
      final prefix = '${currentUid}_';
      final suffix = '_$currentUid';
      if (chatId.startsWith(prefix) && chatId.length > prefix.length) {
        otherUserId = chatId.substring(prefix.length);
      } else if (chatId.endsWith(suffix) && chatId.length > suffix.length) {
        otherUserId = chatId.substring(0, chatId.length - suffix.length);
      }
    }

    if (type == 'match' && (otherUserId.isEmpty || currentUid == null)) {
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _navigateToHomeMatchesTab();
      });
      return;
    }

    if (currentUid == null || otherUserId.isEmpty || otherUserId == currentUid) {
      return;
    }

    final user = await ServiceLocator.userRepository.getUser(otherUserId);
    if (user == null) {
      if (type == 'match' && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _navigateToHomeMatchesTab();
        });
      }
      return;
    }
    if (!mounted) return;

    if (type == 'match') {
      final ctx = _navigatorKey.currentContext;
      if (ctx != null && ctx.mounted) {
        Provider.of<MatchProvider>(ctx, listen: false).addMatch(user);
        Provider.of<DiscoveryProvider>(ctx, listen: false).markUserMatched(
          user.id,
        );
      }
      final alreadyShownMatchScreen =
          data['alreadyShownMatchScreen'] == true ||
          data['alreadyShownMatchScreen'] == 'true';
      if (!alreadyShownMatchScreen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _navigatorKey.currentState?.push(
            MaterialPageRoute(
              builder: (context) => MatchScreen(user: user),
            ),
          );
        });
        return;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _navigatorKey.currentState?.push(
        MaterialPageRoute(
          builder: (context) => ChangeNotifierProvider<ChatProvider>(
            create: (_) => ServiceLocator.createChatProvider(),
            child: ChatScreen(user: user),
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) => ServiceLocator.createCurrentUserProvider(),
        ),
        ChangeNotifierProxyProvider<
          CurrentUserProvider,
          ProfileManagementProvider
        >(
          create: (context) => ServiceLocator.createProfileManagementProvider(
            Provider.of<CurrentUserProvider>(context, listen: false),
          ),
          update: (_, currentUser, previous) {
            // Recreate if user changed (logged in/out as different user)
            // It's safe to use the new reference otherwise since they don't hold much state 
            // except currentUserProvider which needs updating. We'll just return a new one 
            // on every update to keep the reference fresh, as it's cheap to create.
            return ServiceLocator.createProfileManagementProvider(currentUser);
          }
        ),
        ChangeNotifierProxyProvider<CurrentUserProvider, MatchProvider>(
          create: (context) => ServiceLocator.createMatchProvider(
            Provider.of<CurrentUserProvider>(context, listen: false),
          ),
          update: (_, currentUser, previous) {
            if (previous == null || previous.currentUser?.id != currentUser.currentUser?.id) {
              return ServiceLocator.createMatchProvider(currentUser);
            }
            return previous;
          }
        ),
        ChangeNotifierProxyProvider<CurrentUserProvider, LikesProvider>(
          create: (context) => ServiceLocator.createLikesProvider(
            Provider.of<CurrentUserProvider>(context, listen: false),
          ),
          update: (_, currentUser, previous) =>
              previous ?? ServiceLocator.createLikesProvider(currentUser),
        ),
        ChangeNotifierProxyProvider2<
          CurrentUserProvider,
          LikesProvider,
          DiscoveryProvider
        >(
          create: (context) => ServiceLocator.createDiscoveryProvider(
            Provider.of<CurrentUserProvider>(context, listen: false),
          ),
          update: (_, currentUser, likesProvider, previous) {
            final provider =
                previous ?? ServiceLocator.createDiscoveryProvider(currentUser);
            provider.updateIncomingLikerIds(
              likesProvider.likes.map((l) => l.likerId).toSet(),
            );
            return provider;
          },
        ),
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ChangeNotifierProvider(
          create: (_) => NotificationProvider(
            notificationRepository: ServiceLocator.notificationRepository,
          ),
        ),

        ChangeNotifierProvider(
          create: (_) => ServiceLocator.createLoginProvider(),
        ),
      ],
      child: Consumer<ThemeProvider>(
        builder: (context, themeProvider, child) {
          return MaterialApp(
            navigatorKey: _navigatorKey,
            title: 'Soulmate',
            debugShowCheckedModeBanner: false,
            themeMode: themeProvider.themeMode,
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            builder: (context, child) {
              return InAppNotificationOverlay(
                onNotificationTap: (notification) {
                  _handlePushDataNavigation(notification.data);
                },
                child: child ?? const SizedBox.shrink(),
              );
            },
            home: ServiceLocator.authRepository.currentUser != null
                ? const HomeScreen()
                : const LoginScreen(),
          );
        },
      ),
    );
  }
}
