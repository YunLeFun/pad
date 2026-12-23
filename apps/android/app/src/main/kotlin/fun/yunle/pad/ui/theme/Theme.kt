package `fun`.yunle.pad.ui.theme

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.platform.LocalContext
import `fun`.yunle.pad.protocol.PadActionColorToken
import `fun`.yunle.pad.protocol.PadActionPalette
import `fun`.yunle.pad.protocol.PadDeckButtonStyle

// Semantic status tokens harmonized for Material 3 dark and light surfaces.
val PadBlue = Color(0xFF1A73E8)
val PadGreen = Color(0xFF1E8E3E)
val PadGreenDark = Color(0xFF5BB974)
val PadOrange = Color(0xFFE37400)
val PadRed = Color(0xFFD93025)

private val FallbackDarkColors = darkColorScheme(
    primary = Color(0xFF8AB4F8),
    onPrimary = Color(0xFF002D6F),
    primaryContainer = Color(0xFF174EA6),
    onPrimaryContainer = Color(0xFFD2E3FC),
    secondary = Color(0xFFBDC1C6),
    onSecondary = Color(0xFF202124),
    secondaryContainer = Color(0xFF303134),
    onSecondaryContainer = Color(0xFFE8EAED),
    tertiary = Color(0xFF78D9EC),
    error = Color(0xFFF28B82),
    onError = Color(0xFF601410),
    errorContainer = Color(0xFF5C1E1B),
    onErrorContainer = Color(0xFFF9DEDC),
    background = Color(0xFF111216),
    onBackground = Color(0xFFE3E3E8),
    surface = Color(0xFF111216),
    onSurface = Color(0xFFE3E3E8),
    surfaceVariant = Color(0xFF2B2C33),
    onSurfaceVariant = Color(0xFF9EA0AA),
    surfaceContainerLowest = Color(0xFF0C0D10),
    surfaceContainerLow = Color(0xFF18191E),
    surfaceContainer = Color(0xFF1E1F25),
    surfaceContainerHigh = Color(0xFF26272E),
    surfaceContainerHighest = Color(0xFF31323A),
    outline = Color(0xFF474954),
    outlineVariant = Color(0xFF2F3139)
)

private val FallbackLightColors = lightColorScheme(
    primary = Color(0xFF1A73E8),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFD3E3FD),
    onPrimaryContainer = Color(0xFF041E49),
    secondary = Color(0xFF5F6368),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFE3E8EF),
    onSecondaryContainer = Color(0xFF1F242B),
    tertiary = Color(0xFF007B83),
    error = Color(0xFFB3261E),
    onError = Color.White,
    errorContainer = Color(0xFFF9DEDC),
    onErrorContainer = Color(0xFF410E0B),
    background = Color(0xFFF6F7FA),
    onBackground = Color(0xFF1B1C20),
    surface = Color(0xFFF6F7FA),
    onSurface = Color(0xFF1B1C20),
    surfaceVariant = Color(0xFFE2E4EC),
    onSurfaceVariant = Color(0xFF5A5D66),
    surfaceContainerLowest = Color.White,
    surfaceContainerLow = Color(0xFFF0F2F7),
    surfaceContainer = Color(0xFFEAEDF4),
    surfaceContainerHigh = Color(0xFFE3E7F0),
    surfaceContainerHighest = Color(0xFFDCE0EA),
    outline = Color(0xFF747782),
    outlineVariant = Color(0xFFD2D5DF)
)

@Composable
fun YunPadTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    dynamicColor: Boolean = true,
    content: @Composable () -> Unit
) {
    val context = LocalContext.current
    val colorScheme = when {
        dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
            if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        }
        darkTheme -> FallbackDarkColors
        else -> FallbackLightColors
    }
    MaterialTheme(
        colorScheme = colorScheme,
        content = content
    )
}

/**
 * Resolved Material 3 surface, border, and foreground tones for a deck or sheet action key.
 */
data class PadKeyColors(
    val container: Color,
    val icon: Color,
    val label: Color,
    val subtitle: Color,
    val border: Color? = null
)

/**
 * Maps a platform-neutral semantic color token to a harmonized Material 3 accent tone.
 */
fun PadActionColorToken.toMaterialAccent(
    colorScheme: ColorScheme,
    darkTheme: Boolean
): Color = when (this) {
    PadActionColorToken.Blue -> if (darkTheme) Color(0xFF8AB4F8) else Color(0xFF1A65B8)
    PadActionColorToken.Teal -> if (darkTheme) Color(0xFF6DD5C9) else Color(0xFF006A6A)
    PadActionColorToken.Indigo -> if (darkTheme) Color(0xFFB4C5FF) else Color(0xFF4355B9)
    PadActionColorToken.Orange -> if (darkTheme) Color(0xFFFFB77C) else Color(0xFFAE5100)
    PadActionColorToken.Red -> if (darkTheme) Color(0xFFFFB4AB) else Color(0xFFBA1A1A)
    PadActionColorToken.Green -> if (darkTheme) Color(0xFF8DD892) else Color(0xFF2E6C36)
    PadActionColorToken.Pink -> if (darkTheme) Color(0xFFFFB0CD) else Color(0xFF9E3461)
    PadActionColorToken.Purple -> if (darkTheme) Color(0xFFDDB7F6) else Color(0xFF7B4397)
    PadActionColorToken.Gray -> if (darkTheme) Color(0xFFBFC4CF) else Color(0xFF5D616B)
    PadActionColorToken.Accent -> colorScheme.primary
    PadActionColorToken.Primary -> colorScheme.onSurface
    is PadActionColorToken.Hex -> {
        val base = Color(0xFF000000L or (rgb.toLong() and 0xFFFFFFL))
        if (darkTheme) lerp(base, Color.White, 0.28f) else base
    }
}

/**
 * Computes restrained Material 3 tonal key colors for the selected palette preference.
 */
fun resolveActionKeyColors(
    token: PadActionColorToken,
    palette: PadActionPalette,
    style: PadDeckButtonStyle = PadDeckButtonStyle.STANDARD,
    enabled: Boolean = true,
    isActiveHero: Boolean = false,
    colorScheme: ColorScheme,
    darkTheme: Boolean
): PadKeyColors {
    if (!enabled) {
        val disabledFg = colorScheme.onSurfaceVariant.copy(alpha = 0.45f)
        return PadKeyColors(
            container = colorScheme.surfaceContainer.copy(alpha = 0.6f),
            icon = disabledFg,
            label = disabledFg,
            subtitle = disabledFg,
            border = null
        )
    }

    if (isActiveHero && style == PadDeckButtonStyle.DESTRUCTIVE) {
        return PadKeyColors(
            container = colorScheme.errorContainer,
            icon = colorScheme.onErrorContainer,
            label = colorScheme.onErrorContainer,
            subtitle = colorScheme.onErrorContainer.copy(alpha = 0.78f)
        )
    }

    if (style == PadDeckButtonStyle.PRIMARY) {
        return if (palette == PadActionPalette.MINIMAL) {
            PadKeyColors(
                container = colorScheme.inverseSurface,
                icon = colorScheme.inverseOnSurface,
                label = colorScheme.inverseOnSurface,
                subtitle = colorScheme.inverseOnSurface.copy(alpha = 0.76f)
            )
        } else {
            PadKeyColors(
                container = colorScheme.primary,
                icon = colorScheme.onPrimary,
                label = colorScheme.onPrimary,
                subtitle = colorScheme.onPrimary.copy(alpha = 0.80f)
            )
        }
    }

    if (style == PadDeckButtonStyle.ACCENT) {
        return if (palette == PadActionPalette.MINIMAL) {
            PadKeyColors(
                container = colorScheme.surfaceContainerHighest,
                icon = colorScheme.onSurface,
                label = colorScheme.onSurface,
                subtitle = colorScheme.onSurfaceVariant,
                border = colorScheme.outlineVariant
            )
        } else {
            PadKeyColors(
                container = colorScheme.primaryContainer,
                icon = colorScheme.onPrimaryContainer,
                label = colorScheme.onPrimaryContainer,
                subtitle = colorScheme.onPrimaryContainer.copy(alpha = 0.78f)
            )
        }
    }

    val resolved = token.resolved(palette)
    val accent = resolved.toMaterialAccent(colorScheme, darkTheme)
    return when (palette) {
        PadActionPalette.COLORFUL -> PadKeyColors(
            container = lerp(colorScheme.surfaceContainerHigh, accent, if (darkTheme) 0.14f else 0.085f),
            icon = accent,
            label = colorScheme.onSurface,
            subtitle = colorScheme.onSurfaceVariant,
            border = accent.copy(alpha = if (darkTheme) 0.24f else 0.16f)
        )
        PadActionPalette.MONOCHROME -> PadKeyColors(
            container = lerp(colorScheme.surfaceContainerHigh, colorScheme.primary, if (darkTheme) 0.06f else 0.035f),
            icon = colorScheme.primary,
            label = colorScheme.onSurface,
            subtitle = colorScheme.onSurfaceVariant,
            border = colorScheme.outlineVariant.copy(alpha = 0.45f)
        )
        PadActionPalette.MINIMAL -> PadKeyColors(
            container = colorScheme.surfaceContainerHigh,
            icon = colorScheme.onSurface,
            label = colorScheme.onSurface,
            subtitle = colorScheme.onSurfaceVariant,
            border = null
        )
    }
}
