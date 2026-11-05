"""Removes the tokens of scripts the app does not search with from multilingual-e5-small.

The model's vocabulary has 250,002 SentencePiece tokens for about a hundred languages; its
embedding matrix (250,002 x 384) holds 96 of its 118 million parameters. The app's notes are
in Latin script, and other scripts keep their own embeddings in the app (the system's model for
that script). Keeping the 114,742 tokens made of Latin letters, digits, punctuation and symbols
removes 57 % of the parameters; a text in Latin script is tokenized as before, since none of
its tokens is removed.

    python ml/trim_vocabulary.py                 # writes ml/artifacts/e5-small-latin
"""

import argparse
import json
import unicodedata
from pathlib import Path

import torch
from sentence_transformers import SentenceTransformer

import common


def is_latin(piece: str) -> bool:
    """Whether a token consists of Latin letters, ASCII, punctuation, digits, symbols or spaces."""
    for character in piece.replace("▁", ""):
        if character.isascii():
            continue
        if "LATIN" in unicodedata.name(character, ""):
            continue
        # Punctuation, symbols, numbers and separators, except the CJK ones.
        if unicodedata.category(character)[0] in "PSNZ" and ord(character) < 0x3000:
            continue
        return False
    return True


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--base", default=common.BASE_MODEL)
    parser.add_argument("--output", type=Path, default=common.ARTIFACTS / "e5-small-latin")
    args = parser.parse_args()

    model = SentenceTransformer(args.base, device="cpu")
    transformer = model[0]
    tokenizer = transformer.tokenizer
    state = json.loads(tokenizer.backend_tokenizer.to_str())
    vocabulary = state["model"]["vocab"]
    keep = [index for index, (piece, _) in enumerate(vocabulary) if is_latin(piece)]
    remap = {old: new for new, old in enumerate(keep)}

    # The tokenizer: the kept pieces in their old order, special tokens with their new ids.
    state["model"]["vocab"] = [vocabulary[index] for index in keep]
    state["model"]["unk_id"] = remap[state["model"]["unk_id"]]
    for token in state["added_tokens"]:
        token["id"] = remap[token["id"]]
    for special in state["post_processor"]["special_tokens"].values():
        special["ids"] = [remap[i] for i in special["ids"]]

    # The model: the rows of the kept tokens.
    bert = transformer.auto_model
    old_embeddings = bert.embeddings.word_embeddings.weight.data
    # Rounded up to a multiple of 64 with rows no token refers to: 4-bit palettization works on
    # groups of 16 rows.
    rows = (len(keep) + 63) // 64 * 64
    new_embeddings = torch.nn.Embedding(rows, old_embeddings.shape[1], padding_idx=remap[tokenizer.pad_token_id])
    new_embeddings.weight.data = torch.zeros(rows, old_embeddings.shape[1])
    new_embeddings.weight.data[: len(keep)] = old_embeddings[keep]
    bert.embeddings.word_embeddings = new_embeddings
    bert.config.vocab_size = rows
    bert.config.pad_token_id = remap[tokenizer.pad_token_id]

    args.output.mkdir(parents=True, exist_ok=True)
    model.save(str(args.output))
    # Replace the saved tokenizer with the trimmed one; the slow SentencePiece model would
    # still describe the old vocabulary, so it is removed.
    (args.output / "tokenizer.json").write_text(json.dumps(state, ensure_ascii=False))
    (args.output / "sentencepiece.bpe.model").unlink(missing_ok=True)
    config_path = args.output / "tokenizer_config.json"
    config = json.loads(config_path.read_text())
    config.pop("added_tokens_decoder", None)
    config["tokenizer_class"] = "PreTrainedTokenizerFast"
    config_path.write_text(json.dumps(config, indent=2))

    parameters = sum(p.numel() for p in bert.parameters())
    print(f"{len(vocabulary)} -> {len(keep)} tokens, {parameters / 1e6:.1f} M parameters -> {args.output}")
    common.check_same_vectors(args.base, args.output)


if __name__ == "__main__":
    main()
