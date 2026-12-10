import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../domain/repositories/user_repository.dart';
import '../../data/models/like_model.dart';
import 'current_user_provider.dart';

class LikesProvider extends ChangeNotifier {
  final UserRepository _userRepository;
  final CurrentUserProvider _currentUserProvider;
  
  StreamSubscription? _likesSubscription;
  String? _listeningUserId;
  List<LikeModel> _likes = [];
  bool _isLoading = false;

  LikesProvider({
    required UserRepository userRepository,
    required CurrentUserProvider currentUserProvider,
  })  : _userRepository = userRepository,
        _currentUserProvider = currentUserProvider {
    _init();
  }

  List<LikeModel> get likes => _likes;
  int get likeCount => _likes.length;
  List<LikeModel> get pendingLikes => _likes.where((l) => !l.isMutual).toList();
  bool get isLoading => _isLoading;

  void _init() {
    final user = _currentUserProvider.currentUser;
    if (user != null) {
      _listenToLikes(user.id);
    }
    
    _currentUserProvider.addListener(_onUserChanged);
  }

  void _onUserChanged() {
    final user = _currentUserProvider.currentUser;
    if (user != null) {
      if (user.id != _listeningUserId) {
        _listenToLikes(user.id);
      }
    } else {
      _listeningUserId = null;
      _likesSubscription?.cancel();
      _likes = [];
      notifyListeners();
    }
  }

  void _listenToLikes(String userId) {
    _listeningUserId = userId;
    _isLoading = true;
    notifyListeners();

    _likesSubscription?.cancel();
    _likesSubscription = _userRepository.getLikesStream(userId).listen(
      (likesData) {
        _likes = likesData;
        _isLoading = false;
        notifyListeners();
      },
      onError: (error) {
        if (kDebugMode) debugPrint("Error listening to likes: $error");
        _isLoading = false;
        notifyListeners();
      },
    );
  }

  @override
  void dispose() {
    _currentUserProvider.removeListener(_onUserChanged);
    _likesSubscription?.cancel();
    super.dispose();
  }
}
