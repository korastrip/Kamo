#import <Kamo/Kamo.h>

// Defined in start/kernel.m and start/routes.m.
void KamoRegisterMiddleware(KamoApplication *app);
void KamoRegisterRoutes(KamoRouter *router);

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        // Loads .env from the current directory; rootPath defaults to it too.
        KamoApplication *app = [KamoApplication new];

        KamoViewEngine *views = [app useViews];
        [views setGlobal:@"%{title}" forKey:@"appName"];

        // migration:*, db:seed and the default database (DB_PATH).
        [KamoORM registerCommandsWithApplication:app];

        KamoRegisterMiddleware(app);
        KamoRegisterRoutes(app.router);

        // No arguments or `serve`: start the server. Otherwise run a command
        // (`./%{name} routes`, `./%{name} migration:run`...).
        return [app runWithArguments:NSProcessInfo.processInfo.arguments];
    }
}
