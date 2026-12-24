"""The models of the hand for Windows (windows/ChefDriver/Hands/models), made from Google's own files.

    pip install onnx tflite numpy          (and ai-edge-litert onnxruntime for --check)
    python scripts/hand_models.py <folder with both files> <folder to write to> [--check]

https://storage.googleapis.com/mediapipe-models/hand_landmarker/hand_landmarker/float16/1/hand_landmarker.task
https://storage.googleapis.com/mediapipe-models/face_landmarker/face_landmarker/float16/1/face_landmarker.task
Apache License 2.0, see Google's model cards "Hand Tracking (Lite/Full)" and "Face Mesh". Nothing in them is changed: the same numbers, written down as ONNX, so
that ONNX Runtime can read them. --check runs both on the same pictures of noise and compares what comes out.
"""
import hashlib, sys, zipfile
import numpy as np, onnx, tflite
from onnx import TensorProto as T, helper as H, numpy_helper as N

FILES = {
    'hand_landmarker.task': ('fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1', {'hand_detector.tflite': 'palm.onnx', 'hand_landmarks_detector.tflite': 'hand.onnx'}),
    'face_landmarker.task': ('64184e229b263107bc2b804c6625db1341ff2bb731874b0bcc2fe6544e0bc9ff', {'face_landmarks_detector.tflite': 'mesh.onnx'}),
}
OPS = {v: k for k, v in vars(tflite.BuiltinOperator).items() if isinstance(v, int)}
KINDS = {tflite.TensorType.FLOAT32: np.float32, tflite.TensorType.FLOAT16: np.float16, tflite.TensorType.INT32: np.int32}


def convert(data, name):
    model = tflite.Model.GetRootAsModel(data, 0)
    g = model.Subgraphs(0)
    shape = lambda i: [int(v) for v in g.Tensors(i).ShapeAsNumpy()]
    nodes, inits, half = [], {}, {}

    def values(i):
        t = g.Tensors(i)
        raw = model.Buffers(t.Buffer()).DataAsNumpy()
        return None if isinstance(raw, int) or len(raw) == 0 else np.frombuffer(raw.tobytes(), KINDS[t.Type()]).reshape(shape(i))

    def constant(i):
        i = half.get(i, i)
        return values(i)

    def put(array, key):
        """Weights stay in half precision, as they came."""
        if key not in inits:
            inits[key] = N.from_array(array, key)
            if array.dtype == np.float16: nodes.insert(0, H.make_node('Cast', [key], [key + '_f'], to=T.FLOAT))
        return key + '_f' if array.dtype == np.float16 else key

    def add(kind, inputs, output, **more): nodes.append(H.make_node(kind, inputs, [output], **more))

    # Pictures are kept as planes (N, C, H, W) between the first and the last step.
    planes = lambda s: [s[0], s[3], s[1], s[2]]
    v = lambda i: f't{i}'

    def same(size, kernel, stride, dilation=1):
        whole = max(0, (-(-size // stride) - 1) * stride + (kernel - 1) * dilation + 1 - size)
        return whole // 2, whole - whole // 2

    def activate(code, output):
        """The step's own output name, and what comes after it."""
        A = tflite.ActivationFunctionType
        if code == A.NONE: return output, lambda: None
        raw = output + '_raw'
        if code == A.RELU: return raw, lambda: add('Relu', [raw], output)
        assert code == A.RELU6, code
        return raw, lambda: add('Clip', [raw, put(np.float32(0).reshape(()), 'zero'), put(np.float32(6).reshape(()), 'six')], output)

    def options(op, kind):
        o = kind()
        o.Init(op.BuiltinOptions().Bytes, op.BuiltinOptions().Pos)
        return o

    start = g.Inputs(0)
    add('Transpose', ['input'], v(start), perm=[0, 3, 1, 2])
    for n in range(g.OperatorsLength()):
        op = g.Operators(n)
        kind = OPS[model.OperatorCodes(op.OpcodeIndex()).BuiltinCode()]
        i, out = [int(x) for x in op.InputsAsNumpy()], int(op.Outputs(0))
        if kind == 'DEQUANTIZE':
            half[out] = i[0]
        elif kind in ('CONV_2D', 'DEPTHWISE_CONV_2D'):
            deep = kind != 'CONV_2D'
            o = options(op, tflite.DepthwiseConv2DOptions if deep else tflite.Conv2DOptions)
            w = constant(i[1])
            w = w.transpose(3, 0, 1, 2) if deep else w.transpose(0, 3, 1, 2)
            (h, wide), (k1, k2), strides = shape(i[0])[1:3], w.shape[2:], [o.StrideH(), o.StrideW()]
            pads = [0] * 4
            if o.Padding() == tflite.Padding.SAME:
                (top, bottom), (left, right) = same(h, k1, strides[0], o.DilationHFactor()), same(wide, k2, strides[1], o.DilationWFactor())
                pads = [top, left, bottom, right]
            raw, then = activate(o.FusedActivationFunction(), v(out))
            add('Conv', [v(i[0]), put(w.copy(), f'w{n}'), put(constant(i[2]), f'b{n}')], raw, strides=strides, pads=pads, kernel_shape=[k1, k2],
                dilations=[o.DilationHFactor(), o.DilationWFactor()], group=shape(i[0])[3] if deep else 1)
            then()
        elif kind == 'ADD':
            raw, then = activate(options(op, tflite.AddOptions).FusedActivationFunction(), v(out))
            add('Add', [v(i[0]), v(i[1])], raw)
            then()
        elif kind == 'PRELU':
            slope = constant(i[1])
            add('PRelu', [v(i[0]), put(slope.reshape(-1, 1, 1).copy(), f's{n}')], v(out))
        elif kind == 'MAX_POOL_2D':
            o = options(op, tflite.Pool2DOptions)
            pads = [0] * 4
            if o.Padding() == tflite.Padding.SAME:
                (top, bottom), (left, right) = same(shape(i[0])[1], o.FilterHeight(), o.StrideH()), same(shape(i[0])[2], o.FilterWidth(), o.StrideW())
                pads = [top, left, bottom, right]
            add('MaxPool', [v(i[0])], v(out), kernel_shape=[o.FilterHeight(), o.FilterWidth()], strides=[o.StrideH(), o.StrideW()], pads=pads)
        elif kind == 'PAD':
            p = constant(i[1])
            order = [0, 3, 1, 2]
            add('Pad', [v(i[0]), put(np.array([p[a][0] for a in order] + [p[a][1] for a in order], np.int64), f'p{n}')], v(out))
        elif kind == 'RESIZE_BILINEAR':
            o = options(op, tflite.ResizeBilinearOptions)
            way = 'align_corners' if o.AlignCorners() else 'half_pixel' if o.HalfPixelCenters() else 'asymmetric'
            add('Resize', [v(i[0]), '', '', put(np.array(planes(shape(out)), np.int64), f'r{n}')], v(out), mode='linear', coordinate_transformation_mode=way)
        elif kind == 'MEAN':
            assert sorted(int(a) % 4 for a in constant(i[1]).ravel()) == [1, 2]
            add('GlobalAveragePool', [v(i[0])], v(out) + '_g')
            add('Reshape', [v(out) + '_g', put(np.array([1, -1], np.int64), f'm{n}')], v(out))
        elif kind == 'FULLY_CONNECTED':
            raw, then = activate(options(op, tflite.FullyConnectedOptions).FusedActivationFunction(), v(out))
            add('Gemm', [v(i[0]), put(constant(i[1]), f'w{n}'), put(constant(i[2]), f'b{n}')], raw, transB=1)
            then()
        elif kind == 'LOGISTIC':
            add('Sigmoid', [v(i[0])], v(out))
        elif kind == 'RESHAPE':
            add('Transpose', [v(i[0])], v(i[0]) + f'_{n}', perm=[0, 2, 3, 1])
            add('Reshape', [v(i[0]) + f'_{n}', put(np.array(shape(out), np.int64), f'r{n}')], v(out))
        elif kind == 'CONCATENATION':
            assert len(shape(i[0])) == 3
            add('Concat', [v(x) for x in i], v(out), axis=options(op, tflite.ConcatenationOptions).Axis())
        else: raise SystemExit(f'{kind} is not known')
    outputs = [int(g.Outputs(k)) for k in range(g.OutputsLength())]
    names = [g.Tensors(o).Name().decode() for o in outputs]
    for o, called in zip(outputs, names): add('Transpose', [v(o)], called, perm=[0, 2, 3, 1]) if len(shape(o)) == 4 else add('Identity', [v(o)], called)
    graph = H.make_graph(nodes, name, [H.make_tensor_value_info('input', T.FLOAT, shape(start))], [H.make_tensor_value_info(c, T.FLOAT, shape(o)) for o, c in zip(outputs, names)], list(inits.values()))
    made = H.make_model(graph, opset_imports=[H.make_opsetid('', 13)], producer_name='chef-driver scripts/hand_models.py', ir_version=8)
    made.doc_string = 'MediaPipe (Google), Apache License 2.0. Converted from TensorFlow Lite to ONNX; the weights are unchanged.'
    onnx.checker.check_model(made, full_check=True)
    return made


def check(data, made):
    from ai_edge_litert.interpreter import Interpreter
    import onnxruntime as ort
    lite = Interpreter(model_content=data)
    lite.allocate_tensors()
    there, worst = ort.InferenceSession(made.SerializeToString(), providers=['CPUExecutionProvider']), 0
    dice = np.random.default_rng(1)
    for turn in range(6):
        size = there.get_inputs()[0].shape
        # From smooth to rough, as pictures are.
        few = dice.random((1, 7 * 2 ** (turn % 3), 7 * 2 ** (turn % 3), 3), np.float32)
        x = few.repeat(size[1] // few.shape[1] + 1, 1).repeat(size[2] // few.shape[2] + 1, 2)[:, :size[1], :size[2]]
        lite.set_tensor(lite.get_input_details()[0]['index'], x)
        lite.invoke()
        for a, b in zip(sorted(lite.get_output_details(), key=lambda d: d['name']), sorted(there.get_outputs(), key=lambda o: o.name)):
            one, two = lite.get_tensor(a['index']), there.run([b.name], {'input': x})[0]
            worst = max(worst, float(np.abs(one - two).max() / max(1, np.abs(one).max())))
    return worst


if __name__ == '__main__':
    source, target = sys.argv[1:3]
    for file, (sum, models) in FILES.items():
        assert hashlib.sha256(open(f'{source}/{file}', 'rb').read()).hexdigest() == sum, f'{file} is not the one this was made for'
        for inside, name in models.items():
            data = zipfile.ZipFile(f'{source}/{file}').read(inside)
            made = convert(data, name[:-5])
            onnx.save(made, f'{target}/{name}')
            print(name, len(made.SerializeToString()), 'bytes', hashlib.sha256(made.SerializeToString()).hexdigest(), f'differs by {check(data, made):.6f}' if '--check' in sys.argv else '')
