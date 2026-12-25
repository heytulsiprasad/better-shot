// Scrolls public pages with pinned headers like a hand with a wheel, and keeps what a scrolling capture would see.
// The file name has the place of the page in physical pixels, and how high the pinned header is at five places.
import { chromium } from "playwright";
import { mkdirSync, writeFileSync } from "fs";
const pages = {
  tailwind: "https://tailwindcss.com/docs/installation/using-vite",
  nextjs: "https://nextjs.org/docs",
  react: "https://react.dev/learn",
  vue: "https://vuejs.org/guide/introduction.html",
  vite: "https://vite.dev/guide/",
  supabase: "https://supabase.com/docs/guides/getting-started",
  shadcn: "https://ui.shadcn.com/docs",
  appledoc: "https://developer.apple.com/documentation/swiftui",
  iphone: "https://www.apple.com/iphone/",
  hig: "https://developer.apple.com/design/human-interface-guidelines/buttons",
  astro: "https://docs.astro.build/en/getting-started/",
  svelte: "https://svelte.dev/docs/svelte/overview",
  bun: "https://bun.sh/docs",
  linear: "https://linear.app/",
  vercel: "https://vercel.com/",
  framer: "https://www.framer.com/",
  mintlify: "https://mintlify.com/docs",
  docusaurus: "https://docusaurus.io/docs",
  bootstrap: "https://getbootstrap.com/docs/5.3/getting-started/introduction/",
  typescript: "https://www.typescriptlang.org/docs/handbook/intro.html",
  kubernetes: "https://kubernetes.io/docs/concepts/overview/",
  raycast: "https://www.raycast.com/",
  zed: "https://zed.dev/",
  stripe: "https://stripe.com/",
  medium: "https://medium.com/tag/design",
  githubblog: "https://github.blog/",
  blender: "https://www.blender.org/",
  mozilla: "https://www.mozilla.org/en-US/firefox/",
};
const [part, parts] = process.argv.slice(2).map(Number);
const ways = [120, 300, 260, 420, 340, 200, 450, 380, 300, 250];   // of a view with 700 points
mkdirSync("views", { recursive: true });
const browser = await chromium.launch();
await Promise.all(Object.entries(pages).filter((_, n) => n % parts === part).map(async ([name, url]) => {
  for (const scale of [2, 1]) {
    const context = await browser.newContext({ viewport: { width: 1000, height: 700 }, deviceScaleFactor: scale });
    const page = await context.newPage();
    try {
      await page.goto(url, { waitUntil: "load", timeout: 45000 }).catch((e) => console.log(name, "slow:", e.message.split("\n")[0]));
      await page.waitForTimeout(1500);
      await page.mouse.move(500, 400);
      for (let n = 0; n <= ways.length; n++) {
        if (n) await page.mouse.wheel(0, ways[n - 1]);
        await page.waitForTimeout(50);
        let last, shot, place;
        for (let tries = 0; tries < 6; tries++) {
          shot = await page.screenshot({ animations: "allow", caret: "initial" });
          place = await page.evaluate(() => Math.round(window.scrollY * window.devicePixelRatio));
          if (last && last.equals(shot)) break;
          last = shot;
        }
        const pinned = await page.evaluate(() => [60, 280, 500, 720, 940].map((x) => {
          let y = 0;
          for (; y < 350; y++) {
            let e = document.elementFromPoint(x, y), stays = false;
            for (; e; e = e.parentElement) if (["fixed", "sticky"].includes(getComputedStyle(e).position)) { stays = true; break; }
            if (!stays && y > 24) break;
          }
          return Math.round(y * window.devicePixelRatio);
        }).join("_"));
        writeFileSync(`views/${name}@${scale}-${String(n).padStart(2, "0")}-${place}-${pinned}.png`, shot);
      }
      console.log(name, scale, "done");
    } catch (e) { console.log(name, scale, "failed:", e.message.split("\n")[0]); }
    await context.close();
  }
}));
await browser.close();
