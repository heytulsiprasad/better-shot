// Scrolls public pages like a hand with a wheel, and keeps what a scrolling capture would see: a picture right after each
// way, taken again until two are the same. The file name has the place of the page in physical pixels.
import { chromium } from "playwright";
import { mkdirSync, writeFileSync } from "fs";
const pages = {
  wikipedia: "https://en.wikipedia.org/wiki/Harbor_porpoise",
  wikitable: "https://en.wikipedia.org/wiki/List_of_countries_and_dependencies_by_population",
  mdn: "https://developer.mozilla.org/en-US/docs/Web/CSS/CSS_grid_layout",
  github: "https://github.com/swiftlang/swift",
  hackernews: "https://news.ycombinator.com/",
  python: "https://docs.python.org/3/library/functions.html",
  commons: "https://commons.wikimedia.org/wiki/Category:Quality_images_of_lighthouses_in_Germany",
  nasa: "https://www.nasa.gov/",
  apple: "https://www.apple.com/macbook-pro/",
  npr: "https://www.npr.org/",
  guardian: "https://www.theguardian.com/international",
  unsplash: "https://unsplash.com/t/nature",
  ikea: "https://www.ikea.com/us/en/cat/sofas-fu003/",
  stackoverflow: "https://stackoverflow.com/questions/11227809/why-is-processing-a-sorted-array-faster-than-processing-an-unsorted-array",
  swift: "https://docs.swift.org/swift-book/documentation/the-swift-programming-language/thebasics/",
  bbc: "https://www.bbc.com/news",
  craigslist: "https://sfbay.craigslist.org/search/bia",
  imdb: "https://en.wikipedia.org/wiki/List_of_highest-grossing_films",
  verge: "https://www.theverge.com/",
  astronomy: "https://apod.nasa.gov/apod/archivepix.html",
};
const [part, parts] = process.argv.slice(2).map(Number);
const ways = [100, 260, 300, 60, 350, 450, 260, 520, 600, 260, 900, 200];   // of a view with 700 points
mkdirSync("views", { recursive: true });
const browser = await chromium.launch();
await Promise.all(Object.entries(pages).filter((_, n) => n % parts === part).map(async ([name, url]) => {
  for (const scale of [1, 2]) {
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
        writeFileSync(`views/${name}@${scale}-${String(n).padStart(2, "0")}-${place}.png`, shot);
      }
      console.log(name, scale, "done");
    } catch (e) { console.log(name, scale, "failed:", e.message.split("\n")[0]); }
    await context.close();
  }
}));
await browser.close();
