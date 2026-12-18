import 'dart:ui';

// La liste des couleurs utilisées dans l'application
const kColorCakeRed = Color.fromRGBO(169, 56, 56, 1.0);
const kColorTitleBlue = Color.fromRGBO(19, 75, 97, 1.0);
const kColorTitleWhite = Color.fromRGBO(252, 252, 252, 1.0);
const kColorDefaultBackground = Color.fromRGBO(248, 249, 255, 1.0);

const kColorLink = Color.fromRGBO(85, 239, 196, 1.0);
const kColorPeterPan = Color.fromRGBO(0, 184, 148, 1.0);
const kColorElectra = Color.fromRGBO(255, 234, 167, 1.0);
const kColorPostal = Color.fromRGBO(253, 203, 110, 1.0);
const kColorGlacier = Color.fromRGBO(129, 236, 236, 1.0);
const kColorSquid = Color.fromRGBO(0, 206, 201, 1.0);
const kColorTarama = Color.fromRGBO(250, 177, 160, 1.0);
const kColorRetro = Color.fromRGBO(225, 112, 85, 1.0);
const kColorObelix = Color.fromRGBO(116, 185, 255, 1.0);
const kColorOfficial = Color.fromRGBO(9, 132, 227, 1.0);
// A brighter Official derivative (~206°, 69% saturation, 44% lightness).
const kColorOfficialMuted = Color(0xFF237ABD);
// A fuller blue gradient: saturation 75% → 80%, hue kept near Official (210° → 205°).
const kColorOfficialMutedDeep = Color(0xFF155495);
const kColorOfficialMutedBright = Color(0xFF167BC2);
// Close to Official, darkened slightly to retain 4.5:1 with white header text.
const kColorOfficialHeaderBright = Color(0xFF0979D0);
// Neutral workspace tones with the cool hue of the network blue.
const kColorWorkspace = Color(0xFFF4F7FA);
const kColorSurface = Color(0xFFFFFFFF);
const kColorInk = Color(0xFF253746);
const kColorTextMuted = Color(0xFF586B7A);
const kColorOutline = Color(0xFFCED8E1);
const kColorSectionSurface = Color(0xFFEAF0F5);
const kColorSelection = Color(0xFFE4F0FA);
const kColorSalmon = Color.fromRGBO(255, 118, 11, 1.0);
const kColorCarmin = Color.fromRGBO(214, 48, 49, 1.0);
const kColorOriginal = Color.fromRGBO(162, 155, 254, 1.0);
const kColorTinky = Color.fromRGBO(108, 92, 231, 1.0);
const kColorDoll = Color.fromRGBO(253, 121, 168, 1.0);
const kColorFushia = Color.fromRGBO(232, 67, 147, 1.0);
const kColorWinterSky = Color.fromRGBO(223, 230, 233, 1.0);
const kColorRain = Color.fromRGBO(178, 192, 195, 1.0);
const kColorStyx = Color.fromRGBO(99, 110, 114, 1.0);
const kColorSilentNight = Color.fromRGBO(45, 52, 54, 1.0);

// La même liste de couleurs, mais adoucies
const kColorA = 200;

const kColorLinkLight = Color.fromARGB(kColorA, 85, 239, 196);
const kColorPeterPanLight = Color.fromARGB(kColorA, 0, 184, 148);
const kColorElectraLight = Color.fromARGB(kColorA, 255, 234, 167);
const kColorPostalLight = Color.fromARGB(kColorA, 253, 203, 110);
const kColorGlacierLight = Color.fromARGB(kColorA, 129, 236, 236);
const kColorSquidLight = Color.fromARGB(kColorA, 0, 206, 201);
const kColorTaramaLight = Color.fromARGB(kColorA, 250, 177, 160);
const kColorRetroLight = Color.fromARGB(kColorA, 225, 112, 85);
const kColorObelixLight = Color.fromARGB(kColorA, 116, 185, 255);
const kColorOfficialLight = Color.fromARGB(kColorA, 9, 132, 227);
const kColorSalmonLight = Color.fromARGB(kColorA, 255, 118, 11);
const kColorCarminLight = Color.fromARGB(kColorA, 214, 48, 49);
const kColorOriginalLight = Color.fromARGB(kColorA, 162, 155, 254);
const kColorTinkyLight = Color.fromARGB(kColorA, 108, 92, 231);
const kColorDollLight = Color.fromARGB(kColorA, 253, 121, 168);
const kColorFushiaLight = Color.fromARGB(kColorA, 232, 67, 147);
const kColorWinterSkyLight = Color.fromARGB(kColorA, 223, 230, 233);
const kColorRainLight = Color.fromARGB(kColorA, 178, 192, 195);
const kColorStyxLight = Color.fromARGB(kColorA, 99, 110, 114);
const kColorSilentNightLight = Color.fromARGB(kColorA, 45, 52, 54);

// final kColorPostalDark = HSLColor.fromColor(kColorPostal).withLightness(0.5).toColor();
const kColorPostalDark = Color.from(
  alpha: 1.0000,
  red: 0.9882,
  green: 0.6471,
  blue: 0.0118,
  colorSpace: ColorSpace.sRGB,
);
