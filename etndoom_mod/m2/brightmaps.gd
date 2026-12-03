extends RefCounted
## SPDX-License-Identifier: GPL-2.0-or-later
## 俯视采用 Crispy Doom 35b49519 的 src/doom/r_bmaps.c（Doom、Doom II）。
## Copyright (C) 1993–1996 Id Software, Inc., 2005–2014 Simon Howard,
## 2013–2017 Brad Harding, 2017 Fabian Greffrath. 2026-12-03 改为按源索引区间取表。

# 每一对端点构成闭区间，索引 0 仍是正常颜色；这些内置规则均不将其点亮。
const INDEX_RANGES := {
	"blueandgreen": [112, 124, 192, 207, 240, 245],
	"blueandorange": [45, 45, 164, 167, 190, 190, 206, 207, 240, 241, 243, 243],
	"bluegreenbrown": [45, 45, 65, 68, 70, 70, 73, 73, 76, 76, 121, 124, 164, 167, 190, 190, 206, 207, 240, 241, 243, 243],
	"bluegreenbrownred": [43, 43, 65, 68, 116, 116, 121, 125, 164, 167, 172, 172, 175, 175, 205, 207, 240, 245],
	"brighttan": [56, 56, 58, 58, 60, 62, 64, 65, 67, 67, 69, 69, 139, 139, 143, 143, 147, 148, 150, 150],
	"greenonly1": [112, 127],
	"greenonly2": [112, 125],
	"greenonly3": [112, 123],
	"notgray": [4, 4, 9, 79, 112, 255],
	"notgrayorbrown": [4, 4, 9, 63, 112, 125, 152, 255],
	"notgrayorbrown2": [4, 4, 9, 63, 112, 125, 152, 157, 160, 255],
	"redonly": [40, 40, 45, 47, 173, 191],
	"redonly2": [173, 183],
	"yellowonly": [160, 167, 224, 231, 249, 249],
}

const COMMON_TEXTURES := {
	"COMP2": "blueandgreen",
	"COMPSTA1": "notgray",
	"COMPSTA2": "notgray",
	"COMPUTE1": "bluegreenbrownred",
	"COMPUTE2": "bluegreenbrown",
	"COMPUTE3": "blueandorange",
	"EXITSIGN": "notgray",
	"EXITSTON": "redonly",
	"PLANET1": "notgray",
	"SILVER2": "notgray",
	"SILVER3": "notgrayorbrown2",
	"SLADSKUL": "redonly",
	"SW1BRCOM": "redonly",
	"SW1BRIK": "redonly",
	"SW1COMM": "redonly",
	"SW1DIRT": "redonly",
	"SW1MET2": "redonly",
	"SW1STON1": "redonly",
	"SW1STONE": "redonly",
	"SW1STRTN": "redonly",
	"SW2BLUE": "redonly",
	"SW2BRCOM": "greenonly2",
	"SW2BRIK": "greenonly1",
	"SW2BRN1": "greenonly2",
	"SW2BRN2": "greenonly1",
	"SW2BRNGN": "greenonly3",
	"SW2COMM": "greenonly1",
	"SW2COMP": "redonly",
	"SW2DIRT": "greenonly2",
	"SW2EXIT": "notgray",
	"SW2GRAY": "notgray",
	"SW2GRAY1": "notgray",
	"SW2GSTON": "redonly",
	"SW2HOT": "redonly2",
	"SW2MET2": "greenonly1",
	"SW2METAL": "greenonly3",
	"SW2MOD1": "greenonly1",
	"SW2PANEL": "redonly",
	"SW2ROCK": "redonly",
	"SW2SLAD": "redonly",
	"SW2STON1": "greenonly3",
	"SW2STON6": "redonly",
	"SW2STRTN": "greenonly1",
	"SW2TEK": "greenonly1",
	"SW2VINE": "greenonly1",
	"SW2WOOD": "redonly",
	"SW2ZIM": "redonly",
	"WOOD4": "redonly",
	"WOODGARG": "redonly",
	"WOODSKUL": "redonly",
	"LITEBLU1": "notgray",
	"LITEBLU2": "notgray",
	"SW2SATYR": "brighttan",
	"SW2LION": "brighttan",
	"SW2GARG": "brighttan",
}

const DOOM_TEXTURES := {
	"SW2STON2": "redonly",
	"SW2STONE": "greenonly1",
}

const DOOM2_TEXTURES := {
	"SW1BRN1": "redonly",
	"SW1STARG": "redonly",
	"SW1STON2": "redonly",
	"SW2MARB": "redonly",
	"SW2STARG": "greenonly2",
	"SW2STON2": "greenonly2",
	"SW2STONE": "greenonly2",
	"SPCDOOR3": "greenonly1",
	"PIPEWAL1": "greenonly1",
	"TEKLITE2": "greenonly1",
	"TEKBRON2": "yellowonly",
}

const FLAT_NAMES := ["CONS1_1", "CONS1_5", "CONS1_7"]
# src/doom/info.h 中 spritenum_t 的值。旋转/镜像或 PWAD 更换 lump 时仍以逻辑 sprite 为准。
const SPRITES := {
	57: "greenonly3", # SPR_BAR1
	61: "greenonly1", # SPR_BON2
	82: "greenonly2", # SPR_CELL
	83: "yellowonly", # SPR_CELP
	87: "redonly", # SPR_BFUG
	91: "redonly", # SPR_PLAS
}
