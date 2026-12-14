from google import genai

client = genai.Client(vertexai=True, project="zhen-ai-lab", location="global")

response = client.models.generate_content(
    model="gemini-3.7-flash",
    contents="Explain a medical claim in one sentence.",
)

print(response.text)
