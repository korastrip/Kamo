#import <Kamo/Kamo.h>

// Defined in start/kernel.m and start/routes.m.
void KamoRegisterMiddleware(KamoApplication *app);
void KamoRegisterRoutes(KamoRouter *router);

// No arguments or `serve`: start the server. Otherwise run a command
// (`./blog routes`, `./blog migration:run`...). An exception while
// booting prints one error line and exits with 1.
int main(int argc, const char *argv[]) {
    return KamoApplicationMain(argc, argv, ^(KamoApplication *app) {
        KamoViewEngine *views = [app useViews];
        [views setGlobal:@"Blog" forKey:@"appName"];

        // migration:*, db:seed and the default database (DB_PATH).
        [KamoORM registerCommandsWithApplication:app];

        KamoRegisterMiddleware(app);
        KamoRegisterRoutes(app.router);
    });
}
