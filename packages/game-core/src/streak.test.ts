import { describe, expect, it } from "vitest";
import { streakStage, streakStageUp } from "./streak";

describe("streakStage", () => {
  it("sin racha es la fase 0", () => {
    expect(streakStage(0)).toBe(0);
  });

  it("cada fase empieza justo en su umbral (1, 3, 7, 14, 30, 60, 100)", () => {
    expect([1, 2, 3, 6, 7, 13, 14, 29, 30, 59, 60, 99, 100, 365].map(streakStage)).toEqual([
      1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7,
    ]);
  });
});

describe("streakStageUp", () => {
  it("sube el día que se estrena una fase", () => {
    expect(streakStageUp(2, 3)).toBe(true);
    expect(streakStageUp(99, 100)).toBe(true);
  });

  it("no sube dentro de una fase ni al empezar una racha", () => {
    expect(streakStageUp(3, 4)).toBe(false);
    expect(streakStageUp(100, 101)).toBe(false);
    expect(streakStageUp(0, 1)).toBe(false);
  });

  it("al recuperar la racha puede saltar varias fases", () => {
    expect(streakStageUp(1, 7)).toBe(true);
  });
});
