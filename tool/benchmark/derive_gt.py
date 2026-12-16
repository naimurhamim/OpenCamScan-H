"""Derive CamScanner reference quads for each raw benchmark photo.

For every CamScanner output in assets/clean-images, find the raw photo in
assets/raw-images that shares the most SIFT inliers, estimate the homography
CS -> RAW, and project the CS output rectangle into raw-image coordinates.
That projected quad is the corner set CamScanner chose (ground truth proxy).

Outputs (tool/benchmark/out/):
  gt.json            {raw_name: {"cs": cs_name, "inliers": n, "quad": [[x,y]*4] normalized}}
  gt_sheet_*.jpg     raw thumbnails with the reference quad drawn for visual review
"""
import json
import os
import re
import sys

import cv2
import numpy as np

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
RAW_DIR = os.path.join(ROOT, "assets", "raw-images")
CS_DIR = os.path.join(ROOT, "assets", "clean-images")
OUT = os.path.join(os.path.dirname(__file__), "out")
os.makedirs(OUT, exist_ok=True)

FEAT_LONG = 1400


def load_small(path, long_side):
    img = cv2.imread(path, cv2.IMREAD_GRAYSCALE)
    h, w = img.shape[:2]
    s = long_side / max(h, w)
    small = cv2.resize(img, (round(w * s), round(h * s)), interpolation=cv2.INTER_AREA)
    return small, s, (w, h)


def cs_index(name):
    m = re.search(r"_(\d+)\.jpg$", name)
    return int(m.group(1)) if m else 0


def order_quad(pts):
    pts = np.asarray(pts, dtype=np.float64)
    s = pts.sum(axis=1)
    d = pts[:, 1] - pts[:, 0]
    rem = list(range(4))
    tl = rem.pop(int(np.argmin(s[rem])))
    br = rem.pop(int(np.argmax([s[i] for i in rem])))
    tr = rem.pop(int(np.argmin([d[i] for i in rem])))
    bl = rem[0]
    return pts[[tl, tr, br, bl]]


def main():
    sift = cv2.SIFT_create(nfeatures=6000)
    raws = sorted(f for f in os.listdir(RAW_DIR) if f.lower().endswith(".jpg"))
    css = sorted((f for f in os.listdir(CS_DIR) if f.lower().endswith(".jpg")), key=cs_index)

    raw_feats = {}
    for f in raws:
        img, s, size = load_small(os.path.join(RAW_DIR, f), FEAT_LONG)
        kp, des = sift.detectAndCompute(img, None)
        raw_feats[f] = (kp, des, s, size)
        print("raw feats", f, len(kp), file=sys.stderr)

    matcher = cv2.FlannBasedMatcher(dict(algorithm=1, trees=5), dict(checks=64))
    results = {}
    for cf in css:
        cimg, cs_s, (cw, ch) = load_small(os.path.join(CS_DIR, cf), FEAT_LONG)
        ckp, cdes = sift.detectAndCompute(cimg, None)
        best = None
        for rf in raws:
            rkp, rdes, rs, rsize = raw_feats[rf]
            if rdes is None or cdes is None or len(rkp) < 8:
                continue
            knn = matcher.knnMatch(cdes, rdes, k=2)
            good = [m for m, n in (p for p in knn if len(p) == 2) if m.distance < 0.72 * n.distance]
            if len(good) < 12:
                continue
            src = np.float32([ckp[m.queryIdx].pt for m in good])
            dst = np.float32([rkp[m.trainIdx].pt for m in good])
            H, mask = cv2.findHomography(src, dst, cv2.RANSAC, 4.0)
            if H is None:
                continue
            inl = int(mask.sum())
            if best is None or inl > best[1]:
                best = (rf, inl, H, rs, rsize)
        if best is None:
            print("NO MATCH", cf)
            continue
        rf, inl, H, rs, (rw, rh) = best
        cw_s, ch_s = cimg.shape[1], cimg.shape[0]
        corners = np.float32([[0, 0], [cw_s - 1, 0], [cw_s - 1, ch_s - 1], [0, ch_s - 1]]).reshape(-1, 1, 2)
        proj = cv2.perspectiveTransform(corners, H).reshape(-1, 2) / rs
        quad = order_quad(proj)
        norm = (quad / np.array([rw, rh])).tolist()
        print(f"{cf} -> {rf} inliers={inl}")
        prev = results.get(rf)
        if prev is None or inl > prev["inliers"]:
            results[rf] = {"cs": cf, "inliers": inl, "quad": norm, "size": [rw, rh]}

    with open(os.path.join(OUT, "gt.json"), "w", encoding="utf-8") as fh:
        json.dump(results, fh, indent=1)

    missing = [r for r in raws if r not in results]
    print("raw without CS match:", missing)

    # Visual review sheets
    names = raws
    cols, rows = 6, 3
    tw, th = 270, 360
    per = cols * rows
    for si in range(0, len(names), per):
        sheet = np.full((rows * (th + 30) + 10, cols * (tw + 10) + 10, 3), 50, np.uint8)
        for k, rf in enumerate(names[si:si + per]):
            img = cv2.imread(os.path.join(RAW_DIR, rf))
            h, w = img.shape[:2]
            s = min(tw / w, th / h)
            small = cv2.resize(img, (round(w * s), round(h * s)), interpolation=cv2.INTER_AREA)
            if rf in results:
                q = (np.array(results[rf]["quad"]) * [small.shape[1], small.shape[0]]).astype(np.int32)
                cv2.polylines(small, [q.reshape(-1, 1, 2)], True, (0, 255, 0), 2)
            r, c = divmod(k, cols)
            y, x = 10 + r * (th + 30) + 22, 10 + c * (tw + 10)
            sheet[y:y + small.shape[0], x:x + small.shape[1]] = small
            label = f"#{raws.index(rf) + 1} " + (results[rf]["cs"].split("_")[-1].replace(".jpg", "") if rf in results else "-")
            inl = results[rf]["inliers"] if rf in results else 0
            cv2.putText(sheet, f"{label} in={inl}", (x, y - 6), cv2.FONT_HERSHEY_SIMPLEX, 0.55, (0, 255, 255), 1, cv2.LINE_AA)
        cv2.imwrite(os.path.join(OUT, f"gt_sheet_{si // per + 1}.jpg"), sheet, [cv2.IMWRITE_JPEG_QUALITY, 88])


if __name__ == "__main__":
    main()
