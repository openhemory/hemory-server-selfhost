# Ailyworld 音频处理模块使用说明
（iOS 版本 v1.0）
一、相关文件
库文件：libopus_processor.a 、 libaily_kissfft_rms_filter-lib.a 、libopus.a
头文件：opus_processor.h
二、接口说明
音频处理模块内部采用流式 opus 解码及处理流程，接口使用方法及步骤如下：
1、 创建音频处理上下文 
void* opus_processor_create(const OpusProcessorConfig* config);
接口参数：
typedef struct {
 int sample_rate; // 采样率，默认 16000
 int channels; // 声道数，默认 2（立体声）
 int bits_per_sample; // 位深，默认 16
} OpusProcessorConfig;
OpusProcessorConfig 参数配置要求：
sample_rate = 16000; // 采样率，默认 16000
channels =2; // 声道数，默认 2（立体声）
bits_per_sample = 16; // 位深，默认 16
返回值：
void* ctx // 音频处理器上下文指针，作为后面接口的入参使用
注：需要判断返回值，如果返回 NULL，表示音频处理器创建失败
2、 打开 asr 文件 
int opus_processor_open_file (void* ctx, const char* file_path);
接口参数：
ctx：音频处理器上下文指针
file_path：asr 文件路径，APP 从设备端获取到 asr 文件后，直接调用此接口
返回值：
int 数值，表示成功或错误码信息，返回 0 表示成功，其它值请参考如下错误码信息：
typedef enum {
 OPUS_PROCESSOR_SUCCESS = 0,
 OPUS_PROCESSOR_ERROR_FILE_NOT_FOUND = -1,
 OPUS_PROCESSOR_ERROR_DECODER_INIT = -2,
 OPUS_PROCESSOR_ERROR_SO_LIBRARY = -3,
 OPUS_PROCESSOR_ERROR_MEMORY = -4,
 OPUS_PROCESSOR_ERROR_INVALID_PARAM = -5,
 OPUS_PROCESSOR_ERROR_PROCESSING = -6,
 OPUS_PROCESSOR_ERROR_NO_DATA = -7, // 无数据可用
 OPUS_PROCESSOR_ERROR_END_OF_FILE = -8, // 文件结束
 OPUS_PROCESSOR_ERROR_BUFFER_TOO_SMALL = -9 // 缓冲区太小
} OpusProcessorError;
3、 启动 asr 文件处理 
int opus_processor_start(void* ctx);
接口参数：
ctx：音频处理器上下文指针
返回值：
int 数值，表示成功或错误码信息，返回 0 表示成功，其它值请参考上面的错误码信息
4、 实时获取 asr 文件处理结果 
int opus_processor_process_next_chunk(void* ctx,
 uint8_t* buffer,
 int buffer_size,
 int* return_data_size);
描述：
APP 端通过调用此接口进行轮询获取 asr 文件实时处理结果，以便进行流式 pcm 文件播放，每次返回的 pcm 格式音频长
度为 100ms（100ms * 16kHz * 2 字节 = 3200 字节），如果文件最后不足 100ms，则返回实际长度对应的大小。建议以
小于或等于 50ms 的周期轮询调用此接口。
接口参数：
ctx：音频处理器上下文指针
buffer：接收缓冲区指针（字节序列），解码并处理后的 pcm 数据保存到此缓冲区
buffer_size：接收缓冲区大小，要求大小为 3200 字节
return_data_size：实际返回的 pcm 字节数
返回值：
int 数值，返回结果描述如下：
1） 返回 0 —— 表示数据获取成功;
2） 返回 -7 （OPUS_PROCESSOR_ERROR_NO_DATA） —— 表示数据还在处理中，建议延时 20ms 后再次调用查询；
3）返回 -8（OPUS_PROCESSOR_ERROR_END_OF_FILE） —— 表示文件已经处理完毕。
如果返回其它错误信息，则表示参数有误，请调整参数。
5、 APP 流式播放 PCM 数据 
描述：
APP 将实时接收到的数据进行流式播放（例如转为 float 并通过 AVAudioEngine 播放等）。
6、 文件处理完毕销毁上下文 
void opus_processor_destroy(void* ctx);
接口参数：
ctx：音频处理器上下文指针
返回值：
无