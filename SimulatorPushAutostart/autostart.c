// Runs when the library is loaded into an app, so the app needs no code for it.
void simnap_push_start(void);

__attribute__((constructor)) static void simnap_push_autostart(void) {
    simnap_push_start();
}
