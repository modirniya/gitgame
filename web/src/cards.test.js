// @vitest-environment jsdom
import { readdirSync, readFileSync } from "node:fs";
import { expect, it } from "vitest";
import { card } from "./cards.js";

it("keeps a command's flag in one piece where its name wraps", () => {
  const name = card({ id: "k", kind: "command", command: "force" }).querySelector(".name");
  expect(name.textContent).toBe("push --force");
  expect([...name.querySelectorAll(".flag")].map((f) => f.textContent)).toEqual(["--force"]);
  // a name with no flag may still wrap at its hyphen
  expect(card({ id: "k", kind: "command", command: "cherry_pick" }).querySelector(".flag")).toBeNull();
});

it("draws nothing from a data: URL, which the page's policy (client_controller.ex) doesn't load", () => {
  const styles = readdirSync("src").filter((file) => file.endsWith(".css"));
  expect(styles).toContain("cards.css");
  expect(styles.filter((file) => /url\(\s*["']?data:/.test(readFileSync(`src/${file}`, "utf8")))).toEqual([]);
});
