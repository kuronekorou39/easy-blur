package com.easyblur.easy_blur_app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.easyblur.easy_blur_app/video_processor"

    /** 実行中の顔検出。UI スレッドからのみ読み書きする */
    private var faceScanner: FaceScanner? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName
        )

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "processVideo" -> {
                    @Suppress("UNCHECKED_CAST")
                    val args = call.arguments as Map<String, Any>
                    val inputPath = args["inputPath"] as String
                    val outputPath = args["outputPath"] as String
                    val layersJson = args["layersJson"] as String
                    val videoWidth = (args["videoWidth"] as Number).toInt()
                    val videoHeight = (args["videoHeight"] as Number).toInt()
                    val rotationDegrees =
                        (args["rotationDegrees"] as Number).toInt()

                    Thread {
                        try {
                            val processor = VideoMosaicProcessor()
                            processor.process(
                                inputPath = inputPath,
                                outputPath = outputPath,
                                layersJson = layersJson,
                                videoWidth = videoWidth,
                                videoHeight = videoHeight,
                                rotationDegrees = rotationDegrees,
                                onProgress = { progress ->
                                    runOnUiThread {
                                        channel.invokeMethod(
                                            "onProgress",
                                            progress
                                        )
                                    }
                                }
                            )
                            runOnUiThread { result.success(outputPath) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error(
                                    "PROCESS_ERROR",
                                    e.message ?: "不明なエラー",
                                    e.stackTraceToString()
                                )
                            }
                        }
                    }.start()
                }

                "scanFaces" -> {
                    if (faceScanner != null) {
                        result.error(
                            "FACE_SCAN_BUSY",
                            "顔検出はすでに実行中です",
                            null
                        )
                        return@setMethodCallHandler
                    }
                    @Suppress("UNCHECKED_CAST")
                    val args = call.arguments as Map<String, Any>
                    val inputPath = args["inputPath"] as String
                    val intervalMs = (args["intervalMs"] as Number).toLong()
                    val videoWidth = (args["videoWidth"] as Number).toInt()
                    val videoHeight = (args["videoHeight"] as Number).toInt()

                    val scanner = FaceScanner()
                    faceScanner = scanner
                    Thread {
                        try {
                            val samples = scanner.scan(
                                inputPath = inputPath,
                                intervalMs = intervalMs,
                                videoWidth = videoWidth,
                                videoHeight = videoHeight,
                                onProgress = { processed, total, timeMs, faceCount ->
                                    runOnUiThread {
                                        channel.invokeMethod(
                                            "onFaceScanProgress",
                                            mapOf(
                                                "processed" to processed,
                                                "total" to total,
                                                "timeMs" to timeMs.toInt(),
                                                "faceCount" to faceCount
                                            )
                                        )
                                    }
                                }
                            )
                            runOnUiThread {
                                faceScanner = null
                                result.success(samples)
                            }
                        } catch (e: FaceScanCancelledException) {
                            runOnUiThread {
                                faceScanner = null
                                result.error(
                                    "FACE_SCAN_CANCELLED",
                                    e.message,
                                    null
                                )
                            }
                        } catch (e: Throwable) {
                            // モデルの読み込み失敗やメモリ不足も呼び出し元へ返す
                            runOnUiThread {
                                faceScanner = null
                                result.error(
                                    "FACE_SCAN_ERROR",
                                    e.message ?: "不明なエラー",
                                    e.stackTraceToString()
                                )
                            }
                        }
                    }.start()
                }

                "cancelFaceScan" -> {
                    faceScanner?.cancel()
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }
    }
}
