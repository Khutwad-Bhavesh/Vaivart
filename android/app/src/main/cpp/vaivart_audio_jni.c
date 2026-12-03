#include <jni.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lame.h"
#include "FLAC/stream_encoder.h"

typedef struct {
    lame_global_flags *gfp;
    FILE *fp;
    int channels;
    unsigned char *mp3_buf;
    size_t mp3_buf_cap;
} Mp3EncoderContext;

typedef struct {
    FLAC__StreamEncoder *encoder;
    int channels;
    FLAC__int32 *pcm32_buf;
    size_t pcm32_cap;
} FlacEncoderContext;

JNIEXPORT jstring JNICALL
Java_com_vaivart_app_media_NativeAudioEncoder_nativeGetVersions(
        JNIEnv *env,
        jclass clazz) {
    (void)clazz;
    char buf[128];
    snprintf(buf, sizeof(buf), "LAME %s, libFLAC %s", get_lame_short_version(), FLAC__VERSION_STRING);
    return (*env)->NewStringUTF(env, buf);
}

JNIEXPORT jlong JNICALL
Java_com_vaivart_app_media_NativeAudioEncoder_nativeCreateMp3Encoder(
        JNIEnv *env,
        jclass clazz,
        jstring out_path_j,
        jint sample_rate,
        jint channels,
        jint vbr_quality) {
    (void)clazz;
    if (out_path_j == NULL || sample_rate <= 0 || channels < 1 || channels > 2) {
        return 0;
    }

    const char *out_path = (*env)->GetStringUTFChars(env, out_path_j, NULL);
    if (out_path == NULL) return 0;

    FILE *fp = fopen(out_path, "wb+");
    (*env)->ReleaseStringUTFChars(env, out_path_j, out_path);
    if (fp == NULL) return 0;

    lame_global_flags *gfp = lame_init();
    if (gfp == NULL) {
        fclose(fp);
        return 0;
    }

    lame_set_in_samplerate(gfp, sample_rate);
    lame_set_num_channels(gfp, channels);
    lame_set_mode(gfp, channels == 1 ? MONO : JOINT_STEREO);
    lame_set_VBR(gfp, vbr_default);
    int q = vbr_quality;
    if (q < 0) q = 0;
    if (q > 9) q = 9;
    lame_set_VBR_q(gfp, q);
    lame_set_bWriteVbrTag(gfp, 1);

    if (lame_init_params(gfp) < 0) {
        lame_close(gfp);
        fclose(fp);
        return 0;
    }

    Mp3EncoderContext *ctx = (Mp3EncoderContext *)calloc(1, sizeof(Mp3EncoderContext));
    if (ctx == NULL) {
        lame_close(gfp);
        fclose(fp);
        return 0;
    }

    ctx->gfp = gfp;
    ctx->fp = fp;
    ctx->channels = channels;
    ctx->mp3_buf_cap = 32768;
    ctx->mp3_buf = (unsigned char *)malloc(ctx->mp3_buf_cap);
    if (ctx->mp3_buf == NULL) {
        free(ctx);
        lame_close(gfp);
        fclose(fp);
        return 0;
    }

    return (jlong)(intptr_t)ctx;
}

JNIEXPORT jint JNICALL
Java_com_vaivart_app_media_NativeAudioEncoder_nativeEncodeMp3Pcm(
        JNIEnv *env,
        jclass clazz,
        jlong handle,
        jbyteArray pcm_bytes,
        jint byte_length) {
    (void)clazz;
    Mp3EncoderContext *ctx = (Mp3EncoderContext *)(intptr_t)handle;
    if (ctx == NULL || ctx->gfp == NULL || ctx->fp == NULL || pcm_bytes == NULL || byte_length <= 0) {
        return -1;
    }

    int bytes_per_frame = 2 * ctx->channels;
    int num_samples = byte_length / bytes_per_frame;
    if (num_samples <= 0) return 0;

    size_t needed = (size_t)(num_samples * 5 / 4) + 7200;
    if (needed > ctx->mp3_buf_cap) {
        unsigned char *grown = (unsigned char *)realloc(ctx->mp3_buf, needed);
        if (grown == NULL) return -1;
        ctx->mp3_buf = grown;
        ctx->mp3_buf_cap = needed;
    }

    jbyte *raw = (*env)->GetByteArrayElements(env, pcm_bytes, NULL);
    if (raw == NULL) return -1;

    const int16_t *pcm = (const int16_t *)raw;
    int encoded;
    if (ctx->channels == 1) {
        encoded = lame_encode_buffer(
                ctx->gfp,
                pcm,
                NULL,
                num_samples,
                ctx->mp3_buf,
                (int)ctx->mp3_buf_cap);
    } else {
        encoded = lame_encode_buffer_interleaved(
                ctx->gfp,
                (short int *)pcm,
                num_samples,
                ctx->mp3_buf,
                (int)ctx->mp3_buf_cap);
    }

    (*env)->ReleaseByteArrayElements(env, pcm_bytes, raw, JNI_ABORT);

    if (encoded < 0) return -1;
    if (encoded > 0) {
        if (fwrite(ctx->mp3_buf, 1, (size_t)encoded, ctx->fp) != (size_t)encoded) {
            return -1;
        }
    }
    return encoded;
}

JNIEXPORT jboolean JNICALL
Java_com_vaivart_app_media_NativeAudioEncoder_nativeFinishMp3Encoder(
        JNIEnv *env,
        jclass clazz,
        jlong handle,
        jboolean commit) {
    (void)env;
    (void)clazz;
    Mp3EncoderContext *ctx = (Mp3EncoderContext *)(intptr_t)handle;
    if (ctx == NULL) return JNI_FALSE;

    jboolean ok = JNI_TRUE;
    if (commit && ctx->gfp != NULL && ctx->fp != NULL) {
        int flushed = lame_encode_flush(ctx->gfp, ctx->mp3_buf, (int)ctx->mp3_buf_cap);
        if (flushed < 0) {
            ok = JNI_FALSE;
        } else if (flushed > 0) {
            if (fwrite(ctx->mp3_buf, 1, (size_t)flushed, ctx->fp) != (size_t)flushed) {
                ok = JNI_FALSE;
            }
        }
        if (ok) {
            fflush(ctx->fp);
            lame_mp3_tags_fid(ctx->gfp, ctx->fp);
        }
    }

    if (ctx->fp != NULL) fclose(ctx->fp);
    if (ctx->gfp != NULL) lame_close(ctx->gfp);
    if (ctx->mp3_buf != NULL) free(ctx->mp3_buf);
    free(ctx);
    return ok;
}

JNIEXPORT jlong JNICALL
Java_com_vaivart_app_media_NativeAudioEncoder_nativeCreateFlacEncoder(
        JNIEnv *env,
        jclass clazz,
        jstring out_path_j,
        jint sample_rate,
        jint channels,
        jint compression_level) {
    (void)clazz;
    if (out_path_j == NULL || sample_rate <= 0 || channels < 1 || channels > 8) {
        return 0;
    }

    FLAC__StreamEncoder *encoder = FLAC__stream_encoder_new();
    if (encoder == NULL) return 0;

    int level = compression_level;
    if (level < 0) level = 0;
    if (level > 8) level = 8;

    FLAC__bool cfg_ok = true;
    cfg_ok &= FLAC__stream_encoder_set_verify(encoder, false);
    cfg_ok &= FLAC__stream_encoder_set_compression_level(encoder, (unsigned)level);
    cfg_ok &= FLAC__stream_encoder_set_channels(encoder, (unsigned)channels);
    cfg_ok &= FLAC__stream_encoder_set_bits_per_sample(encoder, 16);
    cfg_ok &= FLAC__stream_encoder_set_sample_rate(encoder, (unsigned)sample_rate);

    if (!cfg_ok) {
        FLAC__stream_encoder_delete(encoder);
        return 0;
    }

    const char *out_path = (*env)->GetStringUTFChars(env, out_path_j, NULL);
    if (out_path == NULL) {
        FLAC__stream_encoder_delete(encoder);
        return 0;
    }
    FLAC__StreamEncoderInitStatus init_status =
            FLAC__stream_encoder_init_file(encoder, out_path, NULL, NULL);
    (*env)->ReleaseStringUTFChars(env, out_path_j, out_path);

    if (init_status != FLAC__STREAM_ENCODER_INIT_STATUS_OK) {
        FLAC__stream_encoder_delete(encoder);
        return 0;
    }

    FlacEncoderContext *ctx = (FlacEncoderContext *)calloc(1, sizeof(FlacEncoderContext));
    if (ctx == NULL) {
        FLAC__stream_encoder_finish(encoder);
        FLAC__stream_encoder_delete(encoder);
        return 0;
    }
    ctx->encoder = encoder;
    ctx->channels = channels;
    ctx->pcm32_cap = 16384;
    ctx->pcm32_buf = (FLAC__int32 *)malloc(ctx->pcm32_cap * sizeof(FLAC__int32));
    if (ctx->pcm32_buf == NULL) {
        FLAC__stream_encoder_finish(encoder);
        FLAC__stream_encoder_delete(encoder);
        free(ctx);
        return 0;
    }

    return (jlong)(intptr_t)ctx;
}

JNIEXPORT jboolean JNICALL
Java_com_vaivart_app_media_NativeAudioEncoder_nativeEncodeFlacPcm(
        JNIEnv *env,
        jclass clazz,
        jlong handle,
        jbyteArray pcm_bytes,
        jint byte_length) {
    (void)clazz;
    FlacEncoderContext *ctx = (FlacEncoderContext *)(intptr_t)handle;
    if (ctx == NULL || ctx->encoder == NULL || pcm_bytes == NULL || byte_length <= 0) {
        return JNI_FALSE;
    }

    int total_samples = byte_length / 2;
    int frames = total_samples / ctx->channels;
    if (frames <= 0) return JNI_TRUE;

    size_t needed = (size_t)frames * (size_t)ctx->channels;
    if (needed > ctx->pcm32_cap) {
        FLAC__int32 *grown = (FLAC__int32 *)realloc(ctx->pcm32_buf, needed * sizeof(FLAC__int32));
        if (grown == NULL) return JNI_FALSE;
        ctx->pcm32_buf = grown;
        ctx->pcm32_cap = needed;
    }

    jbyte *raw = (*env)->GetByteArrayElements(env, pcm_bytes, NULL);
    if (raw == NULL) return JNI_FALSE;

    const int16_t *pcm16 = (const int16_t *)raw;
    for (size_t i = 0; i < needed; i++) {
        ctx->pcm32_buf[i] = (FLAC__int32)pcm16[i];
    }

    (*env)->ReleaseByteArrayElements(env, pcm_bytes, raw, JNI_ABORT);

    FLAC__bool ok = FLAC__stream_encoder_process_interleaved(
            ctx->encoder,
            ctx->pcm32_buf,
            (unsigned)frames);
    return ok ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jboolean JNICALL
Java_com_vaivart_app_media_NativeAudioEncoder_nativeFinishFlacEncoder(
        JNIEnv *env,
        jclass clazz,
        jlong handle,
        jboolean commit) {
    (void)env;
    (void)clazz;
    (void)commit;
    FlacEncoderContext *ctx = (FlacEncoderContext *)(intptr_t)handle;
    if (ctx == NULL) return JNI_FALSE;

    FLAC__bool ok = true;
    if (ctx->encoder != NULL) {
        ok = FLAC__stream_encoder_finish(ctx->encoder);
        FLAC__stream_encoder_delete(ctx->encoder);
    }
    if (ctx->pcm32_buf != NULL) free(ctx->pcm32_buf);
    free(ctx);
    return ok ? JNI_TRUE : JNI_FALSE;
}
