#ifndef OPUS_PROCESSOR_H
#define OPUS_PROCESSOR_H

#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>

#ifdef __cplusplus
extern "C" {
#endif


// 错误码定义
typedef enum {
    OPUS_PROCESSOR_SUCCESS = 0,
    OPUS_PROCESSOR_ERROR_FILE_NOT_FOUND = -1,
    OPUS_PROCESSOR_ERROR_DECODER_INIT = -2,
    OPUS_PROCESSOR_ERROR_SO_LIBRARY = -3,
    OPUS_PROCESSOR_ERROR_MEMORY = -4,
    OPUS_PROCESSOR_ERROR_INVALID_PARAM = -5,
    OPUS_PROCESSOR_ERROR_PROCESSING = -6,
    OPUS_PROCESSOR_ERROR_NO_DATA = -7,       // 无数据可用
    OPUS_PROCESSOR_ERROR_END_OF_FILE = -8,   // 文件结束
    OPUS_PROCESSOR_ERROR_BUFFER_TOO_SMALL = -9 // 缓冲区太小
} OpusProcessorError;


// 处理配置
typedef struct {
    int sample_rate;          // 采样率，默认16000
    int channels;             // 声道数，默认2（立体声）
    int bits_per_sample;      // 位深，默认16
} OpusProcessorConfig;


/**
 * 创建处理上下文
 * 返回 ctx 指针
 */
__attribute__((visibility("default")))
void* opus_processor_create(const OpusProcessorConfig* config);

/**
 * 打开Opus文件（轮询模式）
 */
__attribute__((visibility("default")))
int opus_processor_open_file(void* ctx, const char* file_path);

/**
 * 获取处理进度（0.0-1.0）
 */
__attribute__((visibility("default")))
float opus_processor_get_progress(void* ctx);

/**
 * 处理下一个音频块（轮询模式）
 * 输出：100ms 单声道 16k PCM，长度 3200 字节
 */
__attribute__((visibility("default")))
int opus_processor_process_next_chunk(void* ctx,
                                     uint8_t* buffer,
                                     int buffer_size,
                                     int* return_data_size);

/**
 * 开始处理（异步模式）
 */
__attribute__((visibility("default")))
int opus_processor_start(void* ctx);

/**
 * 暂停处理
 */
__attribute__((visibility("default")))
int opus_processor_pause(void* ctx);

/**
 * 恢复处理
 */
__attribute__((visibility("default")))
int opus_processor_resume(void* ctx);

/**
 * 停止处理
 */
__attribute__((visibility("default")))
int opus_processor_stop(void* ctx);


/**
 * 销毁处理上下文
 */
__attribute__((visibility("default")))
void opus_processor_destroy_polling(void* ctx);


/**
 * 获取版本信息
 */
__attribute__((visibility("default")))
const char* opus_processor_get_version(void);


#ifdef __cplusplus
}
#endif

#endif // OPUS_PROCESSOR_H