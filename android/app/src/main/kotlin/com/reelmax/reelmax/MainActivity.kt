package com.reelmax.reelmax

import android.content.pm.ApplicationInfo
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterShellArgs
import java.io.File

class MainActivity : FlutterActivity() {
    override fun getFlutterShellArgs(): FlutterShellArgs {
        val args = super.getFlutterShellArgs()
        // MuMu reports real phone models, but its Vulkan driver can spin on VkFence.
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0 &&
            !intent.hasExtra(FlutterShellArgs.ARG_KEY_TOGGLE_IMPELLER) &&
            (File("/system/etc/mumu-configs").isDirectory || File("/system/bin/nemuinit").isFile)
        ) {
            args.add(FlutterShellArgs.ARG_DISABLE_IMPELLER)
            Log.i("ReelMax", "MuMu detected, disabling Impeller for debug")
        }
        return args
    }
}
