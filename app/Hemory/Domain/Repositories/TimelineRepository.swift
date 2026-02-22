//
//  TimelineRepository.swift
//  Hemory
//
//  时间线数据仓库协议
//

import Foundation

protocol TimelineRepository {
    /// 获取某日时间线（优先本地缓存，后台同步服务端）
    func getTimeline(for date: String) async throws -> DailyTimeline?
    
    /// 从服务端刷新某日时间线（支持 If-None-Match 条件请求）
    func refreshTimeline(for date: String) async throws -> DailyTimeline?
    
    /// 获取日期范围内的摘要数据（用于日历标记）
    func getTimelineRange(from startDate: String, to endDate: String) async throws -> [TimelineRangeSummary]
    
    /// 从本地缓存加载某日时间线
    func getCachedTimeline(for date: String) -> DailyTimeline?
    
    /// 清理过期缓存（超过 30 天）
    func cleanExpiredCache() async
}
