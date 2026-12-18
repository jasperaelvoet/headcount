# /// script
# requires-python = ">=3.11,<3.12"
# dependencies = ["torch==2.5.0", "coremltools==8.3.0", "onnx==1.16.2", "onnx2torch==1.5.15", "onnxruntime==1.20.1", "numpy<2", "setuptools<80", "pillow"]
# ///
"""Convert OpenCV Zoo's SFace (Apache-2.0) to Core ML.

usage: uv run tools/convert_model.py <sface.onnx> <output.mlpackage>
Input: 112x112 RGB aligned face, 0...255. Output: 128-d embedding.
"""
import sys
import coremltools as ct
import numpy as np
import onnx
import onnxruntime as ort
import torch
from onnx2torch import convert
from PIL import Image

src, dst = sys.argv[1], sys.argv[2]
m = onnx.load(src)
print([(i.name, [d.dim_value for d in i.type.tensor_type.shape.dim]) for i in m.graph.input][:1], [n.op_type for n in m.graph.node[:4]])
net = convert(m).eval()
x = torch.randint(0, 256, (1, 3, 112, 112)).float()
with torch.no_grad():
    traced = torch.jit.trace(net, x)
ml = ct.convert(
    traced,
    inputs=[ct.ImageType(name="face", shape=(1, 3, 112, 112), color_layout=ct.colorlayout.RGB)],
    outputs=[ct.TensorType(name="embedding")],
    minimum_deployment_target=ct.target.iOS17,
    compute_precision=ct.precision.FLOAT16,
)
ml.short_description = "SFace face embedding (OpenCV Zoo, Apache-2.0)"
ml.save(dst)

img = np.random.randint(0, 256, (112, 112, 3), np.uint8)
a = ort.InferenceSession(src).run(None, {m.graph.input[0].name: img.transpose(2, 0, 1)[None].astype(np.float32)})[0].ravel()
b = ml.predict({"face": Image.fromarray(img)})["embedding"].ravel()
print("onnx vs coreml cosine:", float(a @ b / np.linalg.norm(a) / np.linalg.norm(b)))
