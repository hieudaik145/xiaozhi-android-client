package com.lhht.ai_assistant.lockwake;

import java.text.Normalizer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Pure lexical gate shared by the optional local verifier and host smoke. */
final class RobotBargeLexical {
    private RobotBargeLexical() {}
    private static final Pattern WORD = Pattern.compile("[\\p{L}]+");
    private static final HashSet<String> ACK = new HashSet<>(Arrays.asList(
        "\u1eeb", "\u1edd", "\u1eebm", "\u1eddm", "v\u00e2ng", "d\u1ea1", "ok", "okay",
        "\u0111\u00fang", "\u0111\u00fang r\u1ed3i", "\u1eeb \u0111\u00fang r\u1ed3i",
        "v\u00e2ng \u0111\u00fang r\u1ed3i", "d\u1ea1 \u0111\u00fang r\u1ed3i"));
    private static final HashSet<String> STOP = new HashSet<>(Arrays.asList(
        "d\u1eebng", "khoan", "th\u00f4i", "\u0111\u1ee3i"));

    // This is a conservative lexical heuristic, NOT speaker identification.
    // Reject bare acknowledgements; single explicit stop words can interrupt.
    static boolean lexicalDecision(String candidate) {
        final Matcher m = WORD.matcher(Normalizer.normalize(candidate.toLowerCase(Locale.ROOT), Normalizer.Form.NFC));
        ArrayList<String> words = new ArrayList<>();
        while (m.find()) words.add(m.group());
        if (words.isEmpty() || ACK.contains(String.join(" ", words))) return false;
        return STOP.contains(words.get(0)) || new HashSet<>(words).size() >= 2;
    }
}
