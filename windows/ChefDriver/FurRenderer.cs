using System.IO;
using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Vortice.D3DCompiler;
using Vortice.Direct3D;
using Vortice.Direct3D11;
using Vortice.DXGI;
using Vortice.Mathematics;

namespace ChefDriver;

/// One part of the face for one frame.
internal readonly record struct FacePart(int Mesh, Matrix4x4 World, Vector3 Colour, bool Glossy);

/// Everything the renderer needs for one frame of one figure.
internal struct FurFrame
{
    public Matrix4x4 Body;
    public Vector3 Middle, Tips, MiddleTwist, TipTwist;
    public float Hue, Clock, Ruffle;
    public List<FacePart> Parts;
}

/// Draws Chef with the graphics card: 36 thin layers of hair on a body, each hair on its own spring. The picture is
/// small and is copied into a WPF bitmap, so it works in any window. Without a graphics card Windows' own software
/// renderer does it. Everything here belongs to one figure except the device, the shaders and the shapes.
internal sealed class FurRenderer
{
    public const int Shells = 36, SolidShells = 12;
    private const int Samples = 4;

    [StructLayout(LayoutKind.Sequential)]
    private struct Scene { public Matrix4x4 View; public Vector4 Middle, Tips, MiddleTwist, TipTwist, Fur; }
    [StructLayout(LayoutKind.Sequential)]
    private struct Part { public Matrix4x4 World; public Vector4 Colour, Layers; }

    // Shared by every figure

    private sealed class Shared
    {
        public required ID3D11Device Device;
        public required ID3D11DeviceContext Context;
        public required ID3D11VertexShader Grow, Place, Corner;
        public required ID3D11PixelShader Skin, Solid, Soft, Paint, Finish;
        public required ID3D11InputLayout HairLayout, PartLayout;
        public required ID3D11Buffer Hair, HairOrder, SceneBuffer, PartBuffer;
        public required int HairCount;
        public required ID3D11ShaderResourceView Coat;
        public required ID3D11SamplerState Tiled;
        public required ID3D11RasterizerState OneSided, TwoSided;
        public required ID3D11BlendState Over;
        public required ID3D11DepthStencilState Look;
        public readonly Dictionary<int, (ID3D11Buffer points, ID3D11Buffer order, int count)> Meshes = [];
    }

    private static readonly object gate = new();
    private static Shared? shared;
    private static int generation;

    /// Makes the shaders and the coat ahead of time, off the UI thread.
    public static void Prewarm() => Task.Run(() => { lock (gate) { try { Ready(); } catch (Exception) { } } });

    private static Shared Ready() => shared ??= Make();

    private static Shared Make()
    {
        ID3D11Device? device = null;
        ID3D11DeviceContext? context = null;
        foreach (var kind in new[] { DriverType.Hardware, DriverType.Warp })
            if (D3D11.D3D11CreateDevice(null, kind, DeviceCreationFlags.BgraSupport, [FeatureLevel.Level_11_1, FeatureLevel.Level_11_0], out device, out context).Success) break;
        if (device is null || context is null) throw new NotSupportedException("Direct3D 11 is not available.");
        using var source = typeof(FurRenderer).Assembly.GetManifestResourceStream("Chef.hlsl")!;
        var text = new StreamReader(source).ReadToEnd();
        ReadOnlyMemory<byte> Compile(string entry, string profile) => Compiler.Compile(text, entry, "Chef.hlsl", profile);
        var grow = Compile("growHair", "vs_5_0");
        var place = Compile("placePart", "vs_5_0");
        ID3D11PixelShader Pixel(string entry) => device.CreatePixelShader(Compile(entry, "ps_5_0").Span);
        var (hair, order) = ChefShapes.Hair();
        return new Shared
        {
            Device = device, Context = context,
            Grow = device.CreateVertexShader(grow.Span), Place = device.CreateVertexShader(place.Span), Corner = device.CreateVertexShader(Compile("corner", "vs_5_0").Span),
            Skin = Pixel("skin"), Solid = Pixel("solidHair"), Soft = Pixel("softHair"), Paint = Pixel("paintPart"), Finish = Pixel("finish"),
            HairLayout = device.CreateInputLayout([
                new("POSITION", 0, Format.R32G32B32_Float, 0, 0), new("NORMAL", 0, Format.R32G32B32_Float, 12, 0), new("LENGTH", 0, Format.R32_Float, 24, 0), new("TEXCOORD", 0, Format.R32G32_Float, 28, 0)], grow.Span),
            PartLayout = device.CreateInputLayout([new("POSITION", 0, Format.R32G32B32_Float, 0, 0), new("NORMAL", 0, Format.R32G32B32_Float, 12, 0)], place.Span),
            Hair = device.CreateBuffer(hair, BindFlags.VertexBuffer), HairOrder = device.CreateBuffer(order, BindFlags.IndexBuffer), HairCount = order.Length,
            SceneBuffer = device.CreateBuffer((uint)Unsafe.SizeOf<Scene>(), BindFlags.ConstantBuffer), PartBuffer = device.CreateBuffer((uint)Unsafe.SizeOf<Part>(), BindFlags.ConstantBuffer),
            Coat = MakeCoat(device, context),
            Tiled = device.CreateSamplerState(new SamplerDescription(Filter.Anisotropic, TextureAddressMode.Wrap, TextureAddressMode.Wrap, TextureAddressMode.Clamp, 0, 8, ComparisonFunction.Never, 0, float.MaxValue)),
            OneSided = device.CreateRasterizerState(new RasterizerDescription(CullMode.Back, FillMode.Solid) { FrontCounterClockwise = true, MultisampleEnable = true }),
            TwoSided = device.CreateRasterizerState(new RasterizerDescription(CullMode.None, FillMode.Solid) { FrontCounterClockwise = true, MultisampleEnable = true }),
            Over = device.CreateBlendState(new BlendDescription(Blend.One, Blend.InverseSourceAlpha, Blend.One, Blend.InverseSourceAlpha)),
            Look = device.CreateDepthStencilState(new DepthStencilDescription(true, DepthWriteMask.Zero, ComparisonFunction.LessEqual)),
        };
    }

    /// The coat: per layer, how bright a hair is and how much of the skin it covers.
    private static ID3D11ShaderResourceView MakeCoat(ID3D11Device device, ID3D11DeviceContext context)
    {
        var (side, pixels) = ChefShapes.Coat(Shells, SolidShells);
        using var texture = device.CreateTexture2D(new Texture2DDescription(Format.R8G8_UNorm, (uint)side, (uint)side, Shells, 0, BindFlags.ShaderResource | BindFlags.RenderTarget, miscFlags: ResourceOptionFlags.GenerateMips));
        var levels = texture.Description.MipLevels;
        for (var i = 0; i < Shells; i++) context.UpdateSubresource(pixels[i], texture, (uint)i * levels, (uint)side * 2);
        var view = device.CreateShaderResourceView(texture);
        context.GenerateMips(view);
        return view;
    }

    // One figure

    private readonly int side;
    private int made = -1;
    private ID3D11Texture2D? smooth, plain, shown, readable;
    private ID3D11RenderTargetView? smoothTarget, shownTarget;
    private ID3D11ShaderResourceView? plainView;
    private ID3D11Texture2D? depth;
    private ID3D11DepthStencilView? depthTarget;
    public WriteableBitmap Picture { get; }

    public FurRenderer(int side)
    {
        this.side = side;
        Picture = new WriteableBitmap(side, side, 96, 96, PixelFormats.Pbgra32, null);
    }

    ~FurRenderer()
    {
        foreach (var part in new IDisposable?[] { smoothTarget, shownTarget, plainView, depthTarget, smooth, plain, shown, readable, depth }) part?.Dispose();
    }

    public void Draw(in FurFrame frame)
    {
        lock (gate)
        {
            try { DrawOnce(frame); }
            catch (SharpGen.Runtime.SharpGenException)
            {
                // The graphics card was reset or taken away: start over once.
                shared = null;
                generation++;
                try { DrawOnce(frame); } catch (SharpGen.Runtime.SharpGenException) { }
            }
        }
    }

    private void Prepare(ID3D11Device device)
    {
        if (made == generation) return;
        ID3D11Texture2D Texture(Format format, BindFlags bind, int samples = 1) => device.CreateTexture2D(new Texture2DDescription(format, (uint)side, (uint)side, 1, 1, bind, sampleCount: (uint)samples));
        smooth = Texture(Format.R16G16B16A16_Float, BindFlags.RenderTarget, Samples);
        plain = Texture(Format.R16G16B16A16_Float, BindFlags.ShaderResource);
        shown = Texture(Format.B8G8R8A8_UNorm, BindFlags.RenderTarget);
        depth = Texture(Format.D32_Float, BindFlags.DepthStencil, Samples);
        readable = device.CreateTexture2D(new Texture2DDescription(Format.B8G8R8A8_UNorm, (uint)side, (uint)side, 1, 1, BindFlags.None, ResourceUsage.Staging, CpuAccessFlags.Read));
        smoothTarget = device.CreateRenderTargetView(smooth);
        shownTarget = device.CreateRenderTargetView(shown);
        plainView = device.CreateShaderResourceView(plain);
        depthTarget = device.CreateDepthStencilView(depth);
        made = generation;
    }

    private static readonly Matrix4x4 camera = Matrix4x4.CreateLookAt(new(0, 0, 6.4f), Vector3.Zero, Vector3.UnitY) * Matrix4x4.CreatePerspectiveFieldOfView(32 * MathF.PI / 180, 1, 1, 100);

    private void DrawOnce(in FurFrame frame)
    {
        var s = Ready();
        Prepare(s.Device);
        var c = s.Context;
        c.UpdateSubresource(new Scene { View = camera, Middle = new(frame.Middle, 0), Tips = new(frame.Tips, 0), MiddleTwist = new(frame.MiddleTwist, 0), TipTwist = new(frame.TipTwist, 0), Fur = new(frame.Hue, frame.Clock, frame.Ruffle, 0) }, s.SceneBuffer);
        void Set(in Part part) => c.UpdateSubresource(part, s.PartBuffer);

        c.ClearRenderTargetView(smoothTarget!, new Color4(0, 0, 0, 0));
        c.ClearDepthStencilView(depthTarget!, DepthStencilClearFlags.Depth, 1, 0);
        c.OMSetRenderTargets(smoothTarget!, depthTarget);
        c.OMSetBlendState(null);
        c.OMSetDepthStencilState(null);
        c.RSSetViewport(0, 0, side, side);
        c.IASetPrimitiveTopology(PrimitiveTopology.TriangleList);
        foreach (var slot in new uint[] { 0, 1 })
        {
            c.VSSetConstantBuffer(slot, slot == 0 ? s.SceneBuffer : s.PartBuffer);
            c.PSSetConstantBuffer(slot, slot == 0 ? s.SceneBuffer : s.PartBuffer);
        }
        c.PSSetSampler(0, s.Tiled);
        c.PSSetShaderResource(0, s.Coat);

        // Skin and the dense hair on it
        void UseHair()
        {
            c.RSSetState(s.OneSided);
            c.IASetInputLayout(s.HairLayout);
            c.IASetVertexBuffer(0, s.Hair, 36);
            c.IASetIndexBuffer(s.HairOrder, Format.R16_UInt, 0);
            c.VSSetShader(s.Grow);
        }
        UseHair();
        c.PSSetShader(s.Skin);
        Set(new() { World = frame.Body, Layers = new(0, 1, 0, 0) });
        c.DrawIndexedInstanced((uint)s.HairCount, 1, 0, 0, 0);
        c.PSSetShader(s.Solid);
        Set(new() { World = frame.Body, Layers = new(1, SolidShells, 0, 0) });
        c.DrawIndexedInstanced((uint)s.HairCount, SolidShells, 0, 0, 0);

        // Face
        c.RSSetState(s.TwoSided);
        c.IASetInputLayout(s.PartLayout);
        c.VSSetShader(s.Place);
        c.PSSetShader(s.Paint);
        foreach (var part in frame.Parts)
        {
            if (!s.Meshes.TryGetValue(part.Mesh, out var mesh))
            {
                var (points, order) = ChefShapes.Mesh(part.Mesh);
                s.Meshes[part.Mesh] = mesh = (s.Device.CreateBuffer(points, BindFlags.VertexBuffer), s.Device.CreateBuffer(order, BindFlags.IndexBuffer), order.Length);
            }
            c.IASetVertexBuffer(0, mesh.points, 24);
            c.IASetIndexBuffer(mesh.order, Format.R16_UInt, 0);
            Set(new() { World = part.World, Colour = new(part.Colour, part.Glossy ? 1 : 0) });
            c.DrawIndexed((uint)mesh.count, 0, 0);
        }

        // The soft outer layers go over the face, from the roots outwards.
        UseHair();
        c.PSSetShader(s.Soft);
        c.OMSetBlendState(s.Over);
        c.OMSetDepthStencilState(s.Look);
        Set(new() { World = frame.Body, Layers = new(SolidShells + 1, Shells - SolidShells, 0, 0) });
        c.DrawIndexedInstanced((uint)s.HairCount, Shells - SolidShells, 0, 0, 0);

        c.ResolveSubresource(plain!, 0, smooth!, 0, Format.R16G16B16A16_Float);
        c.OMSetRenderTargets(shownTarget!);
        c.OMSetBlendState(null);
        c.IASetInputLayout(null);
        c.VSSetShader(s.Corner);
        c.PSSetShader(s.Finish);
        c.PSSetShaderResource(0, plainView!);
        c.RSSetState(s.TwoSided);
        c.Draw(3, 0);
        c.PSUnsetShaderResource(0);
        c.CopyResource(readable!, shown!);
        var map = c.Map(readable!, 0, MapMode.Read);
        try { Picture.WritePixels(new Int32Rect(0, 0, side, side), map.DataPointer, (int)map.RowPitch * side, (int)map.RowPitch); }
        finally { c.Unmap(readable!, 0); }
    }
}
