package com.group2.flightres;

import java.nio.file.Files;
import java.nio.file.Path;

/**
 * Plain non-Application entry point for packaged desktop execution (jpackage app-image).
 * Ensures logs are written to a user-writable folder (%LOCALAPPDATA%\SkyRoyal\logs on Windows)
 * before Logback initializes, then delegates to {@link App#main(String[])}.
 */
public final class Launcher {

    private Launcher() {}

    public static void main(String[] args) {
        configureLogDirectory();
        App.main(args);
    }

    static void configureLogDirectory() {
        if (System.getProperty("skyroyal.log.dir") != null && !System.getProperty("skyroyal.log.dir").isBlank()) {
            return;
        }
        String localAppData = System.getenv("LOCALAPPDATA");
        Path logDir;
        if (localAppData != null && !localAppData.isBlank()) {
            logDir = Path.of(localAppData, "SkyRoyal", "logs");
        } else {
            logDir = Path.of(System.getProperty("user.home", "."), "SkyRoyal", "logs");
        }
        try {
            Files.createDirectories(logDir);
        } catch (Exception ignored) {
            // Logback will fall back gracefully if directory creation fails
        }
        System.setProperty("skyroyal.log.dir", logDir.toAbsolutePath().toString());
    }
}
