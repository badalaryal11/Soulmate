import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_card_swiper/flutter_card_swiper.dart';
import '../../domain/entities/user.dart';
import '../../domain/usecases/get_users_usecase.dart';
import '../../domain/repositories/user_repository.dart';
import '../../core/utils/image_generation_service.dart';

import 'current_user_provider.dart';
import '../../core/utils/rate_limiter.dart';

enum DiscoveryStatus { initial, loading, loaded, error }

class DiscoveryProvider extends ChangeNotifier {
  static const int _maxUsers = 200;
  static const int _maxImageUrls = 300;
  static const int _maxSeenIds = 500;
  static const int _minRightSwipesBeforeSimulatedMatch = 2;
  static const int _maxRightSwipesBeforeSimulatedMatch = 4;

  final GetUsersUseCase _getUsersUseCase;
  final CurrentUserProvider _currentUserProvider;
  final UserRepository _userRepository;

  DiscoveryProvider({
    required GetUsersUseCase getUsersUseCase,
    required CurrentUserProvider currentUserProvider,
    required UserRepository userRepository,
  }) : _getUsersUseCase = getUsersUseCase,
       _currentUserProvider = currentUserProvider,
       _userRepository = userRepository {
    _loadSavedFilters();
  }

  Future<void> _loadSavedFilters() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _minAge = prefs.getDouble('filter_min_age') ?? 18;
      _maxAge = prefs.getDouble('filter_max_age') ?? 100;
      _updateFilteredUsers();
      _filterRevision++;
      notifyListeners();
    } catch (e) {
      debugPrint('Failed to load filters: $e');
    }
  }

  final List<User> _users = [];
  List<User> _filteredUsers = [];
  final Set<String> _usedImageUrls = {};
  final Set<String> _seenUserIds = {};
  final Set<String> _swipedUserIds = {};
  final Set<String> _matchedUserIds = {};
  final Set<String> _incomingLikerIds = {};
  DiscoveryStatus _status = DiscoveryStatus.initial;
  String? _errorMessage;
  String? _lastFirestoreUserId;
  bool _isLoadingUsers = false;
  final Random _random = Random();
  int _rightSwipesSinceLastMatch = 0;
  late int _nextSimulatedMatchSwipeTarget =
      _pickNextSimulatedMatchSwipeTarget();

  List<User> get users => _users;
  List<User> get filteredUsers => _filteredUsers;
  DiscoveryStatus get status => _status;
  String? get errorMessage => _errorMessage;

  int _filterRevision = 0;
  int get filterRevision => _filterRevision;

  String? _selectedGender;
  String? get selectedGender => _selectedGender;

  double _minAge = 18;
  double _maxAge = 100;
  double get minAge => _minAge;
  double get maxAge => _maxAge;

  bool get allCardsSwiped => _filteredUsers.isNotEmpty && _unswipedCount <= 0;

  int _unswipedCount = 0;

  Function(User)? onMatchFound;
  Function(User)? onMatchUndone;

  final List<User> _undoUserStack = [];
  final List<int> _undoIndexStack = [];
  bool get canUndo => _undoUserStack.isNotEmpty;

  /// Updates the known set of user IDs who have already liked the current user
  /// (e.g. from the real-time `likes` subcollection), enabling immediate mutual
  /// match detection even if the deck was loaded earlier.
  void updateIncomingLikerIds(Set<String> likerIds) {
    _incomingLikerIds
      ..clear()
      ..addAll(likerIds);
  }

  /// Marks a user as already matched (e.g. from "Who Liked You") so they do
  /// not trigger a duplicate match later.
  void markUserMatched(String userId) {
    _matchedUserIds.add(userId);
    if (!_swipedUserIds.contains(userId)) {
      _swipedUserIds.add(userId);
      _updateFilteredUsers();
      notifyListeners();
    }
  }

  void _updateFilteredUsers() {
    _filteredUsers = _users.where((user) {
      final matchesAge = user.age >= _minAge && user.age <= _maxAge;
      final userGender = user.gender.trim().toLowerCase();
      final selected = _selectedGender?.trim().toLowerCase();

      final matchesGender =
          selected == null || selected == 'everyone' || userGender == selected;

      return matchesAge && matchesGender;
    }).toList();
    
    _unswipedCount = 0;
    for (var u in _filteredUsers) {
      if (!_swipedUserIds.contains(u.id)) {
        _unswipedCount++;
      }
    }
  }

  Future<void> updateAgeRange(double min, double max) async {
    _minAge = min;
    _maxAge = max;
    _updateFilteredUsers();
    _filterRevision++;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('filter_min_age', min);
      await prefs.setDouble('filter_max_age', max);
    } catch (e) {
      debugPrint('Failed to save filters: $e');
    }
  }

  Future<void> loadUsers({String? gender, bool clearList = false}) async {
    final currentUser = _currentUserProvider.currentUser;
    if (gender != null) {
      _selectedGender = gender;
    } else if (currentUser?.genderPreference != null) {
      _selectedGender = currentUser!.genderPreference;
    }

    if (clearList) {
      _users.clear();
      _filteredUsers.clear();
      _usedImageUrls.clear();
      _seenUserIds.clear();
      _swipedUserIds.clear();
      _matchedUserIds.clear();
      _lastFirestoreUserId = null;
      _rightSwipesSinceLastMatch = 0;
      _nextSimulatedMatchSwipeTarget = _pickNextSimulatedMatchSwipeTarget();
      _filterRevision++;
    }

    // Guard must be checked BEFORE notifyListeners, because the rebuild
    // triggered by notifyListeners can schedule another loadUsers call
    // via addPostFrameCallback before we reach _isLoadingUsers = true.
    if (_isLoadingUsers) return;
    _isLoadingUsers = true;

    if (_users.isEmpty) {
      _status = DiscoveryStatus.loading;
      notifyListeners();
    }

    try {
      // Fetch from Firestore and API via the UseCase
      final allNewUsers = await _getUsersUseCase.call(
        gender: _selectedGender,
        currentUserId: currentUser?.id,
        limit: 20,
        lastUserId: clearList ? null : _lastFirestoreUserId,
      );

      final firestoreUsers = allNewUsers.where((u) => 
        !u.id.startsWith('api_') && 
        !u.id.startsWith('local_') &&
        !u.id.startsWith('reqres_') &&
        int.tryParse(u.id) == null
      ).toList();
      if (firestoreUsers.isNotEmpty) {
        _lastFirestoreUserId = firestoreUsers.last.id;
      }

      final List<User> uniqueUsers = [];
      for (var user in allNewUsers) {
        // Exclude self and already seen users
        if (user.id == currentUser?.id || _seenUserIds.contains(user.id)) {
          continue;
        }

        String finalUrl = user.imageUrl;
        bool isGenerated = false;

        // API users already have real photos — only generate for Firestore users
        if (!user.id.startsWith('api_') &&
            (finalUrl.isEmpty ||
                (!finalUrl.startsWith('http') &&
                    !finalUrl.startsWith('assets/')))) {
          finalUrl = ImageGenerationService.generateProfileImageUrl(user);
          isGenerated = true;
        }

        // Only run image-URL dedup for generated images (limited pool).
        if (isGenerated) {
          int retryCount = 0;
          while (_usedImageUrls.contains(finalUrl) && retryCount < 10) {
            finalUrl = ImageGenerationService.getFallbackUrl(user, finalUrl);
            retryCount++;
          }
        }

        _seenUserIds.add(user.id);
        _usedImageUrls.add(finalUrl);
        uniqueUsers.add(user.copyWith(imageUrl: finalUrl));
      }

      // Shuffle to mix Firestore + API users randomly
      uniqueUsers.shuffle(Random());

      // Prioritize users with shared interests by sorting them to the front
      final currentUserInterests = currentUser?.interests.toSet() ?? {};
      if (currentUserInterests.isNotEmpty) {
        uniqueUsers.sort((a, b) {
          final aShares = a.interests.any((i) => currentUserInterests.contains(i));
          final bShares = b.interests.any((i) => currentUserInterests.contains(i));
          if (aShares && !bShares) return -1;
          if (!aShares && bShares) return 1;
          return 0; // maintain relative order
        });
      }

      _users.addAll(uniqueUsers);

      // Belt-and-suspenders: ensure no duplicate IDs in the list
      final seen = <String>{};
      _users.retainWhere((user) => seen.add(user.id));

      if (_users.length > _maxUsers) {
        _users.removeRange(0, _users.length - _maxUsers);
      }
      if (_usedImageUrls.length > _maxImageUrls) {
        final urlList = _usedImageUrls.toList();
        _usedImageUrls.clear();
        _usedImageUrls.addAll(urlList.skip(urlList.length - _maxImageUrls));
      }
      if (_seenUserIds.length > _maxSeenIds) {
        final idList = _seenUserIds.toList();
        _seenUserIds.clear();
        _seenUserIds.addAll(idList.skip(idList.length - _maxSeenIds));
      }
      if (_swipedUserIds.length > _maxSeenIds) {
        final idList = _swipedUserIds.toList();
        _swipedUserIds.clear();
        _swipedUserIds.addAll(idList.skip(idList.length - _maxSeenIds));
      }
      if (_matchedUserIds.length > _maxSeenIds) {
        final idList = _matchedUserIds.toList();
        _matchedUserIds.clear();
        _matchedUserIds.addAll(idList.skip(idList.length - _maxSeenIds));
      }

      _updateFilteredUsers();

      // Only rebuild CardSwiper entirely if we cleared the list
      if (clearList) {
        _filterRevision++;
      }

      if (_status == DiscoveryStatus.loading ||
          _status == DiscoveryStatus.initial) {
        _status = DiscoveryStatus.loaded;
      }
    } catch (e) {
      if (_users.isEmpty) {
        _status = DiscoveryStatus.error;
        _errorMessage = e.toString();
      }
    } finally {
      _isLoadingUsers = false;
      notifyListeners();
    }
  }

  void userSwiped(User swipedUser, CardSwiperDirection direction) {
    // Save for undo
    _undoUserStack.add(swipedUser);
    _undoIndexStack.add(
      0,
    ); // index no longer meaningful; kept for undo stack symmetry
    if (_undoUserStack.length > 10) {
      _undoUserStack.removeAt(0);
      _undoIndexStack.removeAt(0);
    }

    // Mark as swiped so it won't appear again
    if (!_swipedUserIds.contains(swipedUser.id)) {
      _swipedUserIds.add(swipedUser.id);
      _unswipedCount--;
    }

    if (direction == CardSwiperDirection.right) {
      _handleRightSwipe(swipedUser);
    }

    // Trigger loadUsers asynchronously if running low on cards
    final remainingCards = _filteredUsers.length - _swipedUserIds.length;
    if (remainingCards < 5) {
      loadUsers(gender: _selectedGender);
    }
  }

  void undoSwipe() {
    if (!canUndo) return;
    final lastUser = _undoUserStack.removeLast();
    _undoIndexStack.removeLast();

    // Check if this was a match
    final wasMatch = _matchedUserIds.contains(lastUser.id);

    // Un-mark as swiped and matched so it reappears and can match again
    _swipedUserIds.remove(lastUser.id);
    _matchedUserIds.remove(lastUser.id);

    if (wasMatch && onMatchUndone != null) {
      onMatchUndone!(lastUser);
    }
    
    _updateFilteredUsers();
    _filterRevision++;
    notifyListeners();
  }

  void _handleRightSwipe(User swipedUser) {
    final currentUser = _currentUserProvider.currentUser;
    if (currentUser == null) return;
    _rightSwipesSinceLastMatch++;

    // Persist "like" so mutual matches can be detected in future sessions.
    if (!currentUser.favoriteUserIds.contains(swipedUser.id)) {
      final updatedFavorites = List<String>.from(currentUser.favoriteUserIds)
        ..add(swipedUser.id);

      _currentUserProvider.updateLocalUser(
        currentUser.copyWith(favoriteUserIds: updatedFavorites),
      );

      unawaited(
        _userRepository
            .updateUserField(currentUser.id, {
              'favoriteUserIds': updatedFavorites,
            })
            .catchError((e) {
              debugPrint('Failed to persist like for ${swipedUser.id}: $e');
            }),
      );
    }

    if (_matchedUserIds.contains(swipedUser.id)) return;

    bool hasMatch =
        swipedUser.favoriteUserIds.contains(currentUser.id) ||
        _incomingLikerIds.contains(swipedUser.id);

    // Ensure simulated matches trigger reliably by waiting for a random number
    // of right swipes before guaranteeing a match.
    if (!hasMatch) {
      final canAttemptSimulatedMatch =
          _rightSwipesSinceLastMatch >= _nextSimulatedMatchSwipeTarget;
      if (!canAttemptSimulatedMatch) return;

      // Force a match when the target is reached so it doesn't randomly fail
      hasMatch = true;
    }

    // Only trigger if a listener is actually attached, otherwise we'd waste the match
    if (onMatchFound != null) {
      if (RateLimiter.check(
        'swipe_match_trigger_${swipedUser.id}',
        const Duration(seconds: 1),
      )) {
        _matchedUserIds.add(swipedUser.id);

        // Defer navigation to MatchScreen until after the current frame/animation completes
        final capturedUser = swipedUser;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          onMatchFound?.call(capturedUser);
        });
        WidgetsBinding.instance.ensureVisualUpdate();

        _rightSwipesSinceLastMatch = 0;
        _nextSimulatedMatchSwipeTarget = _pickNextSimulatedMatchSwipeTarget();
      }
    }
  }

  int _pickNextSimulatedMatchSwipeTarget() {
    final range =
        _maxRightSwipesBeforeSimulatedMatch -
        _minRightSwipesBeforeSimulatedMatch +
        1;
    return _minRightSwipesBeforeSimulatedMatch + _random.nextInt(range);
  }
}
