#!/usr/bin/env python3
"""Build TomeVoice's optional Pocket TTS Greek pack from pinned public files.

Run with numpy, onnx and sentencepiece installed in an isolated Python environment.
The model files are downloaded into the supplied cache and never enter Git.
"""

import argparse
import hashlib
import json
import tarfile
import urllib.request
from pathlib import Path

import numpy as np
import onnx
from onnx import helper, numpy_helper
import sentencepiece as spm


PACK = "pocket-tts-greek-int8-v1"
EXPORT = "iezekiel/pocket-tts-greek-onnx"
EXPORT_REV = "799304a60fa9dc04954e290e375e54f4831efbba"
ORIGINAL = "myned-ai/pocket-tts-greek"
ORIGINAL_REV = "36607e4c41841942cae57369f3fa17f4ba620f86"
MODELS = {
    "flow_lm_flow_int8.onnx": "1169204f5b78ad202335e36b94b298771fdf59792f35a7802ea4e44c4e17c802",
    "flow_lm_main_int8.onnx": "13e8741bd49ed083849d1adb511fb1e19655a877c4b9836bfc8fa19bb1b2ad50",
    "mimi_decoder_int8.onnx": "2ed646a967ac31435b6d15514b6d3dd5bd0353afca93cc876573c9ac85c4255a",
    "mimi_encoder_int8.onnx": "e39ccfb9f68bfcfa751b51ece5252ed2282661fa42428b01d021ca612ebfbf44",
    "text_conditioner_int8.onnx": "968e1673de0eb21dc42901ef9efcf2bc2985710dd3e1c75503735f8023e2ac56",
    "bos_before_voice.npy": "b5a8000e3c6d9e03619c855a9290c429eabafc92a4aa20b08163e27583e15927",
    "tokenizer.model": "33f5bc407cab4d5277fee30cd880bb637f5d59a2e699938864e166caca95a361",
}
VOICES = {
    "eleni.wav": "583c41ed2503f11427ab3a747f87395d442a9ca99fe328e635cd23d2fa85cf74",
    "athina.wav": "7af7bf09ac04934f1860c7e6d888d1e4b209eb1fc5bfd115600215da6c3404c8",
    "katerina.wav": "a85b34c31a315e16a13e0997ad352ef0ba1499e7c96577b563d82417ef6089e5",
    "sophia.wav": "105cb0eabea695fe4c72f637a4e2e99719c93ab91232638d608d7af711586bb1",
    "spyros.wav": "32a6289aa30afb77f4ad33369acf0600ba6e3e123bc2ba029a9352c1eb92ddc4",
    "kostas.wav": "fe1007c6ee95c320da293c7f232a21ed9ebd56f149c9c619b07714c274b1f018",
    "nikos.wav": "9a88054a5e4c3d92cbfa71396590489c6e57806d14008d80d4d0ee3f351abacd",
    "giorgos.wav": "47a8597eeee5408d2c4374d1cb70ff547a607017c9d70750d5f90e8a1453bc3d",
}


def sha256(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def get_file(cache, repo, revision, remote_path, digest):
    path = cache / Path(remote_path).name
    if not path.exists():
        url = f"https://huggingface.co/{repo}/resolve/{revision}/{remote_path}"
        temporary = path.with_suffix(path.suffix + ".part")
        urllib.request.urlretrieve(url, temporary)
        if sha256(temporary) != digest:
            raise ValueError(f"Unexpected SHA-256 for {remote_path}")
        temporary.replace(path)
    if sha256(path) != digest:
        raise ValueError(f"Unexpected SHA-256 for {path}")
    return path


def build(cache, output):
    cache.mkdir(parents=True, exist_ok=True)
    for name, digest in MODELS.items():
        get_file(cache, EXPORT, EXPORT_REV, "onnx/greek/" + name, digest)
    for name, digest in VOICES.items():
        get_file(cache, ORIGINAL, ORIGINAL_REV, "voices/" + name, digest)

    # The Greek configuration inserts a learned BOS embedding before the
    # reference voice. Sherpa 1.13.8 feeds the encoder output as-is. Put this
    # one concatenation in the ONNX encoder, using the original BOS tensor.
    encoder = onnx.load(cache / "mimi_encoder_int8.onnx")
    graph = encoder.graph
    old_output = graph.output[0].name
    bos = np.load(cache / "bos_before_voice.npy", allow_pickle=False)
    graph.initializer.append(numpy_helper.from_array(bos.astype(np.float32), name="greek_bos_before_voice"))
    graph.node.append(helper.make_node("Concat", ["greek_bos_before_voice", old_output],
                                       ["greek_voice_embedding"], axis=1, name="PrependGreekVoiceBOS"))
    graph.output[0].name = "greek_voice_embedding"
    graph.output[0].type.tensor_type.shape.dim[1].dim_param = "voice_frames_with_bos"
    onnx.checker.check_model(encoder)
    encoder_path = cache / "mimi_encoder_greek_int8.onnx"
    onnx.save(encoder, encoder_path)

    tokenizer = spm.SentencePieceProcessor(model_file=str(cache / "tokenizer.model"))
    vocab = {tokenizer.id_to_piece(i): i for i in range(tokenizer.get_piece_size())}
    scores = {tokenizer.id_to_piece(i): tokenizer.get_score(i) for i in range(tokenizer.get_piece_size())}
    for name, contents in (("vocab.json", vocab), ("token_scores.json", scores)):
        (cache / name).write_text(json.dumps(contents, ensure_ascii=False), encoding="utf-8", newline="\n")

    notice = cache / "NOTICE.txt"
    notice.write_text(
        "Pocket TTS Greek by Myned AI, based on Pocket TTS by Kyutai. CC BY 4.0.\n"
        f"Original model and voice prompts: https://huggingface.co/{ORIGINAL}/tree/{ORIGINAL_REV}\n"
        f"INT8 ONNX conversion by iezekiel: https://huggingface.co/{EXPORT}/tree/{EXPORT_REV}\n"
        "Conversion uses lomotron/pocket-tts-onnx-export (MIT). The eight reference recordings are CC0 "
        "Mozilla Common Voice cuts as described in the original model card.\n"
        "TomeVoice adaptation: prepend the original Greek voice BOS tensor to the encoder output, "
        "convert the original SentencePiece vocabulary and scores to sherpa-onnx JSON, and package the files. "
        "No retraining or additional quantisation.\n"
        "Licence: https://creativecommons.org/licenses/by/4.0/legalcode\n"
        "Use the synthetic voices responsibly and do not impersonate the reference speakers.\n",
        encoding="utf-8", newline="\n",
    )
    files = {name: cache / name for name in MODELS if name.endswith(".onnx") and name != "mimi_encoder_int8.onnx"}
    files.update({encoder_path.name: encoder_path, "vocab.json": cache / "vocab.json",
                  "token_scores.json": cache / "token_scores.json", "NOTICE.txt": notice})
    files.update({"voices/" + name: cache / name for name in VOICES})
    output.parent.mkdir(parents=True, exist_ok=True)
    with tarfile.open(output, "w:bz2", format=tarfile.USTAR_FORMAT, compresslevel=9) as tar:
        for name, path in sorted(files.items()):
            info = tarfile.TarInfo(f"{PACK}/{name}")
            info.size = path.stat().st_size
            info.mode = 0o644
            with path.open("rb") as f:
                tar.addfile(info, f)
    print(f"{output}: {output.stat().st_size} bytes, SHA-256 {sha256(output)}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    build(args.cache, args.output)
