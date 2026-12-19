# Contributing

```sh
npm test                        # the watcher
cd app && swift test            # the apps, needs a Mac
./build.sh && open dist/Trippy.app
```

`npx wrangler dev` runs the watcher and the landing page here. Add a case to `test.js` or `app/Tests` for anything you change, and run the tests before you open a pull request.

How it fits together: [ARCHITECTURE.md](../docs/ARCHITECTURE.md). Adding an API to watch: [WATCHER.md](../docs/WATCHER.md).
