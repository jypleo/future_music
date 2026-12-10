package com.ryanheise.audioservice

import android.app.NotificationManager
import android.app.Service
import android.content.Context
import androidx.core.app.ServiceCompat
import java.lang.reflect.Modifier

// 在 MainActivity 仍绑定 AudioService 时协助彻底退出前台状态并移除媒体通知。
// 通过按静态字段类型匹配，避免引入传递依赖并兼容 Release R8 混淆。
object AudioServiceForegroundBridge {
    private const val NOTIFICATION_ID = 1124

    fun stopForegroundRemove() {
        val service = runCatching {
            val clazz = Class.forName("com.ryanheise.audioservice.AudioService")
            val field = clazz.declaredFields.firstOrNull {
                Modifier.isStatic(it.modifiers) && it.type == clazz
            } ?: return
            field.isAccessible = true
            field.get(null) as? Service
        }.getOrNull() ?: return
        ServiceCompat.stopForeground(service, ServiceCompat.STOP_FOREGROUND_REMOVE)
        val manager = service.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        manager?.cancel(NOTIFICATION_ID)
    }
}
