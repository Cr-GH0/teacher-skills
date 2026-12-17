"""Group independent, unpadded JIS B4 PDFs into physical sheets."""
import argparse
from contextlib import ExitStack
from pathlib import Path

import pymupdf as pdf


def prepare(paths, out, mode, reverse=False):
    if mode not in ("auto", "manual") or (mode == "auto" and reverse):
        raise ValueError("--reverse-back 只适用于 manual")
    if not paths:
        raise ValueError("需要独立材料 PDF")
    with ExitStack() as stack:
        merged = stack.enter_context(pdf.open())
        sheets = []
        for path in paths:
            doc = stack.enter_context(pdf.open(str(path)))
            if not doc.is_pdf or doc.needs_pass or not len(doc):
                raise ValueError(f"无法读取 PDF：{path}")
            for page in doc:
                w, h = page.rect.width, page.rect.height
                if abs(w * 25.4 / 72 - 364) > 1.1 or abs(h * 25.4 / 72 - 257) > 1.1:
                    raise ValueError(f"{path} 第 {page.number+1} 面尺寸不符，请核对 JIS B4 横向")
                image = page.get_pixmap(colorspace=pdf.csGRAY, alpha=False)
                if image.samples.count(255) == image.width * image.height:
                    raise ValueError(f"{path} 第 {page.number+1} 面全白，请先核实材料边界并移除补白")
            start = len(merged)
            merged.insert_pdf(doc)
            for i in range(0, len(doc), 2):
                back = start + i + 1 if i + 1 < len(doc) else None
                sheets.append((start + i, back, f"{Path(path).name} 第{i+1}面"))
            if len(doc) % 2:
                merged.new_page(width=w, height=h)

        pairs = [s for s in sheets if s[1] is not None]
        singles = [s for s in sheets if s[1] is None]
        jobs = {"duplex.pdf": list(range(len(merged)))}
        if mode == "manual":
            jobs = {"1-front.pdf": [s[0] for s in pairs + singles]}
            if pairs:
                jobs["2-back.pdf"] = [s[1] for s in (pairs[::-1] if reverse else pairs)]
        out = Path(out)
        out.mkdir(parents=True, exist_ok=False)
        for name, indices in jobs.items():
            with pdf.open() as result:
                result.insert_pdf(merged)
                result.select(indices)
                result.save(str(out / name), garbage=2, deflate=True)
            with pdf.open(str(out / name)) as check:
                if len(check) != len(indices):
                    raise ValueError(f"{name} 输出页数错误")
                for page, source in zip(check, indices):
                    if page.get_pixmap().digest != merged[source].get_pixmap().digest:
                        raise ValueError(f"{name} 第 {page.number+1} 面与来源不符，勿打印")
        print(f"共 {len(sheets)} 张，双面 {len(pairs)} 张，单面 {len(singles)} 张")
        for index, (front, back, label) in enumerate(sheets, 1):
            pos = index if mode == "auto" else (pairs + singles).index(sheets[index-1]) + 1
            if back is None:
                other = "留白"
            elif mode == "auto":
                other = str(back + 1)
            else:
                other = str(len(pairs) + 1 - pos if reverse else pos)
            print(f"装订第 {index} 张 | {label} | 正面文件页 {front+1 if mode=='auto' else pos} | 背面 {other}")
        if mode == "manual" and pairs:
            first = len(pairs) if reverse else 1
            print(f"仅回纸前 {len(pairs)} 张，正面文件第 {first} 张最先进纸。第二次按文件顺序打印。")
        return jobs


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", nargs="+", type=Path)
    parser.add_argument("--out", required=True, type=Path, help="新输出目录，不能已存在")
    parser.add_argument("--mode", choices=("auto", "manual"), required=True)
    parser.add_argument("--reverse-back", action="store_true")
    args = parser.parse_args()
    try:
        prepare(args.files, args.out, args.mode, args.reverse_back)
    except (ValueError, OSError, RuntimeError) as error:
        parser.error(str(error))
