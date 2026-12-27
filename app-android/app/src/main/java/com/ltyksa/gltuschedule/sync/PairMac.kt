package com.ltyksa.gltuschedule.sync

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalContext
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import com.ltyksa.gltuschedule.MainActivity

@Composable
internal fun PairMac() {
    val sync = (LocalContext.current as? MainActivity)?.macSync ?: return
    val scanner = rememberLauncherForActivityResult(ScanContract()) { result ->
        result.contents?.let(sync::scan)
    }
    Text("Mac 课表 · "+sync.status, style = MaterialTheme.typography.bodyMedium)
    Row {
        TextButton(onClick = {
            scanner.launch(ScanOptions().setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                .setPrompt("扫描 Mac 课表的配对码").setBeepEnabled(false).setOrientationLocked(false))
        }) { Text("扫码配对") }
        if (sync.paired) {
            TextButton(onClick = sync::refresh) { Text("立即同步") }
            TextButton(onClick = sync::forget) { Text("解除配对") }
        }
    }
}
