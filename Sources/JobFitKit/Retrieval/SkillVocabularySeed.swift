import Foundation

/// Starting vocabulary (brief 5).
///
/// Hand written and deliberately small. It covers the concepts job postings ask for in the
/// domain this is used in, and it is meant to grow from observed retrieval failures rather than
/// from an attempt to enumerate the field. Every entry here should be traceable to a query that
/// failed without it.
///
/// `narrower` is one-way on purpose: YOLO is evidence of computer vision, and "computer vision"
/// on its own is not evidence of YOLO.
extension SkillVocabulary {
    public static let seed: [Entry] = [
        // Broad fields. These are the entries that earn their keep: a posting asks for the field
        // and a portfolio names the tool.
        Entry(canonical: "Machine Learning",
              aliases: ["ML", "machine learning techniques", "machine learning algorithms"],
              narrower: ["supervised", "unsupervised", "classification", "regression",
                         "scikit-learn", "XGBoost", "random forest", "gradient boosting",
                         "training", "model", "dataset", "hyperparameter", "evaluation"]),
        Entry(canonical: "Deep Learning",
              aliases: ["DL", "neural networks", "deep learning frameworks"],
              narrower: ["PyTorch", "TensorFlow", "Keras", "CNN", "RNN", "LSTM",
                         "transformer", "BERT", "fine-tuning", "quantized"]),
        Entry(canonical: "Computer Vision",
              aliases: ["CV", "vision", "image processing", "modern computer vision"],
              narrower: ["object detection", "segmentation", "YOLO", "YOLOv8", "YOLOv11",
                         "OpenCV", "SAM", "FastSAM", "U2-Net", "DINO", "annotation",
                         "mAP", "IoU", "Dice", "image", "detection", "Core ML"]),
        Entry(canonical: "Natural Language Processing",
              aliases: ["NLP", "language processing"],
              narrower: ["BERT", "DistilBERT", "transformer", "tokenization", "embedding",
                         "text classification", "summarization", "Whisper", "speech-to-text"]),
        Entry(canonical: "Large Language Models",
              aliases: ["LLM", "LLMs", "LLM inference", "generative AI"],
              narrower: ["Llama", "GPT", "prompt", "RAG", "LangChain", "LangGraph",
                         "agent", "quantized", "MLX", "inference", "context"]),
        Entry(canonical: "Retrieval Augmented Generation",
              aliases: ["RAG", "RAG architectures", "retrieval-augmented generation"],
              narrower: ["vector database", "ChromaDB", "embedding", "similarity search",
                         "retrieval", "reranker", "chunk"]),
        Entry(canonical: "Vector Databases",
              aliases: ["vector database", "vectordb", "vector databases", "similarity search"],
              narrower: ["ChromaDB", "pgvector", "embedding", "cosine", "index"]),
        Entry(canonical: "Time Series Forecasting",
              aliases: ["time-series", "time series", "forecasting", "time-series modeling"],
              narrower: ["ARIMA", "LSTM", "XGBoost", "trading", "signal", "backtest"]),

        // Languages and tools. Mostly normalisation, since these already match by keyword.
        Entry(canonical: "Python", aliases: ["python3", "py"],
              narrower: ["pandas", "numpy", "scikit-learn", "FastAPI", "PyTorch", "TensorFlow"]),
        Entry(canonical: "Swift", aliases: ["swiftui", "swift ui"],
              narrower: ["Xcode", "Core ML", "MLX", "Metal", "iOS", "macOS"]),
        Entry(canonical: "SQL", aliases: ["sql"], narrower: ["PostgreSQL", "Postgres", "BigQuery", "query"]),
        Entry(canonical: "PostgreSQL", aliases: ["postgres", "psql"], narrower: ["SQL", "pgvector"]),
        Entry(canonical: "FastAPI", aliases: ["fast api"], narrower: ["Python", "API", "endpoint"]),
        Entry(canonical: "Docker", aliases: ["containerization", "containers"], narrower: ["deployment", "container"]),
        Entry(canonical: "PyTorch", aliases: ["torch", "pytorch"], narrower: ["training", "model", "CNN"]),
        Entry(canonical: "TensorFlow", aliases: ["tensorflow", "tf", "keras"], narrower: ["training", "model", "CNN"]),
        Entry(canonical: "OpenCV", aliases: ["cv2", "open cv"], narrower: ["image", "detection"]),
        Entry(canonical: "Git", aliases: ["github", "version control"], narrower: ["repository"]),

        // Non-technical requirements that postings state and resumes phrase differently.
        Entry(canonical: "Software Engineering",
              aliases: ["software development", "software engineer"],
              narrower: ["pipeline", "deployment", "architecture", "production", "API", "system"]),
        Entry(canonical: "Leadership",
              aliases: ["led a team", "team lead", "leading", "mentoring"],
              narrower: ["led", "mentored", "coordinated", "managed", "collaborated", "partnered"]),
        Entry(canonical: "Research",
              aliases: ["research experience", "publication"],
              narrower: ["paper", "conference", "thesis", "benchmark", "experiment", "published"]),
        Entry(canonical: "Computer Science Degree",
              aliases: ["computer science", "BS", "MS", "bachelor", "master", "degree"],
              narrower: ["Bachelor", "GPA", "University", "Universitas", "coursework"]),
    ]
}
