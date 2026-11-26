package com.group2.flightres;

import com.group2.flightres.config.AppConfig;
import com.group2.flightres.config.BrandConfig;
import com.group2.flightres.service.FlightService;
import com.group2.flightres.util.AppSession;
import com.group2.flightres.util.ThemeManager;
import javafx.application.Application;
import javafx.application.Platform;
import javafx.fxml.FXMLLoader;
import javafx.scene.Parent;
import javafx.scene.Scene;
import javafx.scene.control.Alert;
import javafx.stage.Stage;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.io.IOException;

public class App extends Application {

    private static final Logger logger = LoggerFactory.getLogger(App.class);

    private static final int DEFAULT_WIDTH = 1280;
    private static final int DEFAULT_HEIGHT = 760;
    private static final int MIN_WIDTH = 1024;
    private static final int MIN_HEIGHT = 680;

    @Override
    public void start(Stage stage) throws IOException {
        FXMLLoader loader = new FXMLLoader(
                getClass().getResource("/com/group2/flightres/fxml/main-shell.fxml"));
        Parent root = loader.load();

        Scene scene = new Scene(root, DEFAULT_WIDTH, DEFAULT_HEIGHT);
        ThemeManager.getInstance().registerScene(scene);

        stage.setTitle(BrandConfig.WINDOW_TITLE);
        stage.setScene(scene);
        stage.setMinWidth(MIN_WIDTH);
        stage.setMinHeight(MIN_HEIGHT);
        stage.setResizable(true);
        stage.show();

        logStartupDbDiagnostics(stage);
    }

    private static void logStartupDbDiagnostics(Stage stage) {
        Thread t = new Thread(() -> {
            AppConfig cfg = null;
            try {
                cfg = AppConfig.getInstance();
                int upcoming = new FlightService().countUpcomingFlights();
                logger.info("Sky Royal Desktop DB: {}:{}/{} | upcomingFlights={}",
                        cfg.getDbHost(), cfg.getDbPort(), cfg.getDbName(), upcoming);
                AppSession.setDbStatus(cfg.getDbHost(), cfg.getDbPort(), cfg.getDbName(), upcoming);
            } catch (Exception e) {
                logger.warn("Sky Royal Desktop DB startup check failed: {}", e.getMessage());
                final String host = cfg != null ? cfg.getDbHost() : AppConfig.DEFAULT_DB_HOST;
                final int port = cfg != null ? cfg.getDbPort() : AppConfig.DEFAULT_DB_PORT;
                final String dbName = cfg != null ? cfg.getDbName() : AppConfig.DEFAULT_DB_NAME;
                final boolean authError = isAuthFailure(e);
                Platform.runLater(() -> showDatabaseUnreachableAlert(stage, host, port, dbName, authError));
            }
        }, "sr-startup-db-diag");
        t.setDaemon(true);
        t.start();
    }

    private static boolean isAuthFailure(Throwable t) {
        Throwable cur = t;
        while (cur != null) {
            String msg = cur.getMessage();
            if (msg != null && (msg.toLowerCase().contains("password authentication failed")
                    || msg.toLowerCase().contains("no password supplied"))) {
                return true;
            }
            cur = cur.getCause();
        }
        return false;
    }

    private static void showDatabaseUnreachableAlert(Stage stage, String host, int port, String dbName, boolean authError) {
        Alert alert = new Alert(Alert.AlertType.ERROR);
        alert.setTitle("Database Connection Error");
        if (authError) {
            alert.setHeaderText("PostgreSQL rejected the database password");
            alert.setContentText("Sky Royal connected to PostgreSQL on " + host + ":" + port
                    + " (database '" + dbName + "'), but authentication failed.\n\n"
                    + "Please check the password in config\\skyroyal.local.properties and relaunch Sky Royal.");
        } else {
            alert.setHeaderText("Cannot connect to PostgreSQL");
            alert.setContentText("Sky Royal could not reach PostgreSQL on " + host + ":" + port
                    + " (database '" + dbName + "').\n\n"
                    + "Please start PostgreSQL (open Windows Services and start postgresql-x64-18), then relaunch Sky Royal.");
        }
        if (stage != null && stage.isShowing()) {
            alert.initOwner(stage);
        }
        alert.show();
    }

    public static void main(String[] args) {
        launch(args);
    }
}
