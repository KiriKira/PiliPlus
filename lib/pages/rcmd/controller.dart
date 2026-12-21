import 'dart:math' show max;

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/rcmd_source.dart';
import 'package:PiliPlus/pages/common/common_controller.dart'
    show RefreshImplMixin;
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:PiliPlus/utils/extension/scroll_controller_ext.dart';
import 'package:PiliPlus/utils/grid.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/rendering.dart' show SliverGridRegularTileLayout;
import 'package:flutter/scheduler.dart' show SchedulerBinding;

class RcmdController extends CommonListController with RefreshImplMixin {
  late bool enableSaveLastData = Pref.enableSaveLastData;

  /// 可在设置页切换后立即生效，无需重启
  RcmdSource rcmdSource = Pref.rcmdSource;

  int? lastRefreshAt;
  late bool savedRcmdTip = Pref.savedRcmdTip;

  /// 由视图提供，用于计算一屏能放下多少张卡片
  SliverGridDelegateWithExtentAndRatio? gridDelegate;

  /// 刷新时最多连续请求的次数（App 端一次只返回约 10 条）
  static const int _maxRefreshRequests = 5;

  /// 取不到布局信息时按一屏 10 张估算
  static const int _fallbackItemsPerScreen = 10;

  /// 本次请求是否为刷新（第一页）
  bool _isFirstPage = true;

  /// 上次请求拿到的条数，为 0 时不在布局后自动续载，避免空结果下的连续请求
  int _lastFetchCount = 0;

  @override
  bool get isEnd => false;

  @override
  void onInit() {
    super.onInit();
    page = 0;
    scrollController.addListener(_checkPreload);
    queryData();
  }

  /// 当前视口一屏能完整铺满的卡片数（行数向上取整）
  int get _itemsPerScreen {
    if (gridDelegate?.layoutCache case final SliverGridRegularTileLayout layout
        when scrollController.hasClients &&
            scrollController.position.hasViewportDimension &&
            layout.mainAxisStride > 0) {
      final rows =
          (scrollController.position.viewportDimension / layout.mainAxisStride)
              .ceil();
      return max(1, rows) * layout.crossAxisCount;
    }
    return _fallbackItemsPerScreen;
  }

  Future<LoadingState> _fetch(int freshIdx) => switch (rcmdSource) {
    RcmdSource.app => VideoHttp.rcmdVideoListApp(freshIdx: freshIdx),
    // 桌面端：与官方 Windows 客户端一致，每次请求 30 条
    RcmdSource.desktop => VideoHttp.rcmdVideoList(
      freshIdx: freshIdx,
      ps: 30,
      desktop: true,
    ),
    RcmdSource.web => VideoHttp.rcmdVideoList(freshIdx: freshIdx, ps: 20),
  };

  @override
  Future<LoadingState> customGetData() async {
    _isFirstPage = page == 0;
    if (!_isFirstPage) {
      final res = await _fetch(page);
      _lastFetchCount = switch (res) {
        Success(:final List response) => response.length,
        _ => 0,
      };
      return res;
    }

    // 刷新时连续请求，直到够铺满一屏再一起显示，
    // 避免先出现 10 条、再一批批往下补的跳动
    final list = [];
    var freshIdx = page;
    for (var i = 0; i < _maxRefreshRequests; i++) {
      final res = await _fetch(freshIdx);
      if (res case Success(:final List response)) {
        freshIdx++;
        list.addAll(response);
        if (list.length >= _itemsPerScreen) break;
      } else {
        if (list.isEmpty) {
          _lastFetchCount = 0;
          return res;
        }
        break;
      }
    }
    // queryData 成功后会再 page++，这里先补上多请求的页数
    page = freshIdx - 1;
    _lastFetchCount = list.length;
    return Success(list);
  }

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (isLoading) return;
    await super.queryData(isRefresh);
    // 布局更新后再检查一次，保证视口下方始终预留一屏内容；
    // 上一批为空（如全部被过滤）时不自动连发，等用户继续滑动再说
    if (_lastFetchCount > 0) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _checkPreload());
    }
  }

  /// 视口下方剩余内容不足一屏时提前加载下一批
  void _checkPreload() {
    if (isLoading || !scrollController.hasClients) return;
    if (loadingState.value is! Success) return;
    final position = scrollController.position;
    if (!position.hasContentDimensions || !position.hasViewportDimension) {
      return;
    }
    if (position.extentAfter < position.viewportDimension) {
      onLoadMore();
    }
  }

  @override
  bool handleError(String? errMsg) {
    return enableSaveLastData;
  }

  @override
  void handleListResponse(List dataList) {
    if (enableSaveLastData && _isFirstPage) {
      if (loadingState.value case Success(:final response)) {
        if (response != null && response.isNotEmpty) {
          if (savedRcmdTip) {
            lastRefreshAt = dataList.length;
          }
          if (response.length > 200) {
            dataList.addAll(response.take(50));
          } else {
            dataList.addAll(response);
          }
        }
      }
    }
  }

  @override
  Future<void> onRefresh() {
    page = 0;
    isEnd = false;
    return queryData();
  }

  void toTopAndRefresh() {
    scrollController.jumpToTop();
    showRefresh();
  }
}
