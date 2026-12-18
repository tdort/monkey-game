// World-space textured surface (same look as the Godot version's triplanar
// materials): any box or cylinder gets the texture at the same scale, no UVs needed.
Shader "MonkeyGame/Triplanar"
{
    Properties
    {
        _MainTex ("Texture", 2D) = "white" {}
        _Scale ("Scale", Float) = 0.4
        _Stretch ("Stretch", Vector) = (1, 1, 1, 0)
        _Color ("Tint", Color) = (1, 1, 1, 1)
    }
    SubShader
    {
        Tags { "RenderType" = "Opaque" }
        LOD 200
        CGPROGRAM
        #pragma surface surf Lambert noforwardadd
        #pragma target 3.0
        sampler2D _MainTex;
        float _Scale;
        float4 _Stretch;
        fixed4 _Color;
        struct Input
        {
            float3 worldPos;
            float3 worldNormal;
        };
        void surf (Input IN, inout SurfaceOutput o)
        {
            float3 p = IN.worldPos * _Stretch.xyz * _Scale;
            float3 n = abs(IN.worldNormal);
            n /= (n.x + n.y + n.z + 1e-5);
            fixed4 c = tex2D(_MainTex, p.zy) * n.x + tex2D(_MainTex, p.xz) * n.y + tex2D(_MainTex, p.xy) * n.z;
            o.Albedo = c.rgb * _Color.rgb;
            o.Alpha = 1;
        }
        ENDCG
    }
    FallBack "Diffuse"
}
